// Twin: Settings' `src/hyprland_input/gesture_model.rs`,
// copied whole; the page's form and list use that one, the
// utility writes `gestures.lua` with this one. The authority both follow
// is `docs/gesture-vectors.json`: a change to the
// rules goes there first, then to both copies.

//! A touchpad gesture as `gestures.lua` holds it, read with the base's own
//! rules (`hyprnux-configs`' `lib/gestures.lua` and its
//! `docs/gesture-vectors.json`), and what Hyprland makes of a list of them.
//!
//! - [`parse_entry`] reads one entry of the `gestures` list: every rule it
//!   breaks is an [`Issue`] that skips it; an unknown key, or a parameter
//!   its action doesn't use, is only noted and left out. An entry naming
//!   a removed shortcut is read as its successor, without a word, as the
//!   base does.
//! - [`read_file`] reads the whole table the way the base does: a missing
//!   or other `version` gives the defaults (those of the desktops' axis,
//!   [`defaults`]) and a problem; each entry is
//!   checked (a disabled one too), the list sorted (one direction, then an
//!   axis or both pinch directions, then any), and of two with the same
//!   fingers, direction and modifiers the later one is removed. The
//!   options beside the list are checked against Hyprland's bounds.
//! - [`conflicts`] is what the page says about a list: an exact duplicate
//!   (Hyprland refuses the second one: the page blocks the write), a
//!   gesture that can never fire (the directions it covers are all taken
//!   by more precise ones), a pinch libinput won't see with tap off while
//!   dragging with as many fingers, a two-finger pinch the app under the
//!   pointer gets too.

use serde_json::{Map, Value};

/// The format's version.
pub const VERSION: u64 = 1;

/// The keys an entry may hold, in the order the file writes them and the
/// base reports them.
pub const ENTRY_KEYS: [&str; 13] = [
    "fingers",
    "direction",
    "action",
    "mode",
    "level",
    "workspace",
    "shortcut",
    "target",
    "command",
    "mods",
    "scale",
    "any_app",
    "enabled",
];

/// The parameters an action may take.
const PARAMETERS: [&str; 6] = [
    "mode",
    "level",
    "workspace",
    "shortcut",
    "target",
    "command",
];

/// The file's top-level keys.
#[cfg(test)]
pub const FILE_KEYS: [&str; 6] = [
    "version",
    "gestures",
    "swipe",
    "touch",
    "close_max_timeout",
    "scrolling",
];

/// The longest special workspace name and command line, in characters.
pub const WORKSPACE_MAX: usize = 64;
pub const COMMAND_MAX: usize = 512;
/// The longest shortcut, in bytes.
pub const SHORTCUT_MAX: usize = 128;
/// Shortcuts that no longer exist, each read as its successor when a file
/// entry names it (`(removed, successor)`), as the base does (`REMOVED_SHORTCUTS`
/// in `hyprnux-configs`' `lib/gestures.lua`). Only for gestures files written
/// before the overview's removal; to be removed together with
/// hyprnux-configs' `REMOVED_SHORTCUTS` in `lib/gestures.lua`.
const REMOVED_SHORTCUTS: &[(&str, &str)] = &[(
    "hyprnux-shell/overviewToggle",
    "hyprnux-shell/launcherToggle",
)];
/// The shell's catalog: one of its actions turned off entirely is absent
/// for the base.
pub const SHELL_SOURCE: &str = "hyprnux-shell";
/// `scale`'s and a zoom `level`'s bounds.
pub const SCALE_MIN: f64 = 0.5;
pub const SCALE_MAX: f64 = 2.0;
pub const LEVEL_MIN: f64 = 1.1;
pub const LEVEL_MAX: f64 = 10.0;

/// Which way the fingers go.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub enum Direction {
    Up,
    Down,
    Left,
    Right,
    Horizontal,
    Vertical,
    Any,
    PinchClose,
    PinchOpen,
    Pinch,
}

impl Direction {
    pub const ALL: [Self; 10] = [
        Self::Up,
        Self::Down,
        Self::Left,
        Self::Right,
        Self::Horizontal,
        Self::Vertical,
        Self::Any,
        Self::PinchClose,
        Self::PinchOpen,
        Self::Pinch,
    ];

    /// The file's word.
    pub fn word(self) -> &'static str {
        match self {
            Self::Up => "up",
            Self::Down => "down",
            Self::Left => "left",
            Self::Right => "right",
            Self::Horizontal => "horizontal",
            Self::Vertical => "vertical",
            Self::Any => "any",
            Self::PinchClose => "pinch_close",
            Self::PinchOpen => "pinch_open",
            Self::Pinch => "pinch",
        }
    }

    pub fn from_word(word: &str) -> Option<Self> {
        Self::ALL.into_iter().find(|d| d.word() == word)
    }

    /// Hyprland's word (`hl.gesture`'s `direction`): `any` is `swipe`,
    /// the fingers closing `pinchout`, spreading `pinchin`.
    #[cfg(test)]
    pub fn hypr(self) -> &'static str {
        match self {
            Self::Any => "swipe",
            Self::PinchClose => "pinchout",
            Self::PinchOpen => "pinchin",
            other => other.word(),
        }
    }

    pub fn is_pinch(self) -> bool {
        matches!(self, Self::PinchClose | Self::PinchOpen | Self::Pinch)
    }

    /// Left or right, up or down: the only directions a workspace swipe
    /// and an adjustment take.
    pub fn is_axis(self) -> bool {
        matches!(self, Self::Horizontal | Self::Vertical)
    }

    /// Its place in the base's sort: one direction first, then an axis or
    /// both pinch directions, then any.
    pub fn rank(self) -> u8 {
        match self {
            Self::Up
            | Self::Down
            | Self::Left
            | Self::Right
            | Self::PinchClose
            | Self::PinchOpen => 0,
            Self::Horizontal | Self::Vertical | Self::Pinch => 1,
            Self::Any => 2,
        }
    }

    /// The single directions it answers to.
    pub fn covers(self) -> &'static [Direction] {
        match self {
            Self::Up => &[Self::Up],
            Self::Down => &[Self::Down],
            Self::Left => &[Self::Left],
            Self::Right => &[Self::Right],
            Self::Horizontal => &[Self::Left, Self::Right],
            Self::Vertical => &[Self::Up, Self::Down],
            Self::Any => &[Self::Up, Self::Down, Self::Left, Self::Right],
            Self::PinchClose => &[Self::PinchClose],
            Self::PinchOpen => &[Self::PinchOpen],
            Self::Pinch => &[Self::PinchClose, Self::PinchOpen],
        }
    }

    /// The directions of its own kind (a swipe's or a pinch's), in the
    /// order a free one is looked for.
    pub fn siblings(self) -> &'static [Direction] {
        if self.is_pinch() {
            &[Self::PinchClose, Self::PinchOpen, Self::Pinch]
        } else {
            &[
                Self::Up,
                Self::Down,
                Self::Left,
                Self::Right,
                Self::Horizontal,
                Self::Vertical,
                Self::Any,
            ]
        }
    }
}

/// The modifier keys held during a gesture, as a set.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default, PartialOrd, Ord)]
pub struct Mods(u8);

impl Mods {
    /// The words, in the order the base sends them.
    pub const WORDS: [&'static str; 4] = ["SUPER", "CTRL", "ALT", "SHIFT"];
    pub const NONE: Mods = Mods(0);
    pub const SUPER: Mods = Mods(1);

    pub fn has(self, word: &str) -> bool {
        Self::WORDS
            .iter()
            .position(|w| *w == word)
            .is_some_and(|bit| self.0 & (1 << bit) != 0)
    }

    pub fn with(self, word: &str) -> Self {
        match Self::WORDS.iter().position(|w| *w == word) {
            Some(bit) => Mods(self.0 | (1 << bit)),
            None => self,
        }
    }

    pub fn is_empty(self) -> bool {
        self.0 == 0
    }

    /// The words held, in [`Self::WORDS`] order.
    pub fn words(self) -> Vec<&'static str> {
        Self::WORDS.into_iter().filter(|w| self.has(w)).collect()
    }

    /// The file's text: the words one space apart, `""` for none.
    pub fn text(self) -> String {
        self.words().join(" ")
    }

    /// Reads the file's text: `""` for none, else words of
    /// [`Self::WORDS`], each once, one space apart, in any order.
    pub fn parse(text: &str) -> Option<Self> {
        if text.is_empty() {
            return Some(Self::NONE);
        }
        text.split(' ').try_fold(Mods::NONE, |mods, word| {
            (Self::WORDS.contains(&word) && !mods.has(word)).then(|| mods.with(word))
        })
    }
}

/// A floating window's mode.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FloatMode {
    Toggle,
    Float,
    Tile,
}

impl FloatMode {
    pub const ALL: [Self; 3] = [Self::Toggle, Self::Float, Self::Tile];

    pub fn word(self) -> &'static str {
        match self {
            Self::Toggle => "toggle",
            Self::Float => "float",
            Self::Tile => "tile",
        }
    }

    pub fn from_word(word: &str) -> Option<Self> {
        Self::ALL.into_iter().find(|m| m.word() == word)
    }
}

/// The cursor zoom's mode.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ZoomMode {
    Toggle,
    Mult,
    /// Follows the fingers: a pinch only.
    Live,
}

impl ZoomMode {
    pub const ALL: [Self; 3] = [Self::Toggle, Self::Mult, Self::Live];

    pub fn word(self) -> &'static str {
        match self {
            Self::Toggle => "toggle",
            Self::Mult => "mult",
            Self::Live => "live",
        }
    }

    pub fn from_word(word: &str) -> Option<Self> {
        Self::ALL.into_iter().find(|m| m.word() == word)
    }
}

/// What an adjustment changes.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Adjust {
    Volume,
    Brightness,
}

impl Adjust {
    pub fn word(self) -> &'static str {
        match self {
            Self::Volume => "volume",
            Self::Brightness => "brightness",
        }
    }
}

/// What a gesture does.
#[derive(Debug, Clone, PartialEq)]
pub enum Action {
    Move,
    Resize,
    /// `fullscreen`, or `maximize` when `maximize`.
    Fullscreen {
        maximize: bool,
    },
    Float(FloatMode),
    Close,
    Workspace,
    /// A special workspace, by its name.
    Special(String),
    ScrollMove,
    Zoom {
        mode: ZoomMode,
        /// For `toggle` and `mult`; `None` for `live`.
        level: Option<f64>,
    },
    /// A catalog action, `<source>/<id>`.
    Shortcut(String),
    /// Back, or forward when `forward`.
    Page {
        forward: bool,
    },
    Adjust(Adjust),
    /// A command line, handed to Hyprland's `exec_cmd` as data.
    Command(String),
}

/// The file's action words, in the order the base lists them.
pub const ACTION_WORDS: [&str; 13] = [
    "move",
    "resize",
    "fullscreen",
    "float",
    "close",
    "workspace",
    "special",
    "scroll_move",
    "zoom",
    "shortcut",
    "page",
    "adjust",
    "command",
];

impl Action {
    /// The file's `action` word.
    pub fn word(&self) -> &'static str {
        match self {
            Self::Move => "move",
            Self::Resize => "resize",
            Self::Fullscreen { .. } => "fullscreen",
            Self::Float(_) => "float",
            Self::Close => "close",
            Self::Workspace => "workspace",
            Self::Special(_) => "special",
            Self::ScrollMove => "scroll_move",
            Self::Zoom { .. } => "zoom",
            Self::Shortcut(_) => "shortcut",
            Self::Page { .. } => "page",
            Self::Adjust(_) => "adjust",
            Self::Command(_) => "command",
        }
    }

    /// Hyprland's native actions follow the fingers; a shortcut, a page
    /// and a command run once the fingers are lifted (a zoom follows them
    /// only in its `live` mode). An adjustment steps as they move.
    pub fn follows_fingers(&self) -> bool {
        match self {
            Self::Shortcut(_) | Self::Page { .. } | Self::Command(_) => false,
            Self::Zoom { mode, .. } => *mode == ZoomMode::Live,
            _ => true,
        }
    }

    /// A native Hyprland action, whose pinch ignores `scale`.
    pub fn is_native(&self) -> bool {
        !matches!(
            self,
            Self::Shortcut(_) | Self::Page { .. } | Self::Command(_) | Self::Adjust(_)
        )
    }
}

/// The parameters the action `word` takes.
pub fn parameters_of(word: &str) -> &'static [&'static str] {
    match word {
        "fullscreen" | "float" => &["mode"],
        "zoom" => &["mode", "level"],
        "special" => &["workspace"],
        "shortcut" => &["shortcut"],
        "page" | "adjust" => &["target"],
        "command" => &["command"],
        _ => &[],
    }
}

/// One gesture.
#[derive(Debug, Clone, PartialEq)]
pub struct Gesture {
    pub fingers: u8,
    pub direction: Direction,
    pub action: Action,
    pub mods: Mods,
    /// As the entry gives it; `None`: none (1).
    pub scale: Option<f64>,
    pub any_app: bool,
    pub enabled: bool,
}

impl Gesture {
    /// A plain enabled gesture.
    pub fn new(fingers: u8, direction: Direction, action: Action) -> Self {
        Self {
            fingers,
            direction,
            action,
            mods: Mods::NONE,
            scale: None,
            any_app: false,
            enabled: true,
        }
    }

    /// What Hyprland compares to refuse a duplicate: fingers, direction,
    /// modifiers.
    pub fn slot(&self) -> (u8, Direction, Mods) {
        (self.fingers, self.direction, self.mods)
    }

    /// Its first rule broken, if any (a gesture the form built).
    pub fn check(&self) -> Result<(), Issue> {
        match parse_entry(&Value::Object(self.to_entry()), None) {
            Ok(_) => Ok(()),
            Err(mut issues) => Err(issues.remove(0)),
        }
    }

    /// The entry as the file and the store hold it: its keys in
    /// [`ENTRY_KEYS`] order, only the parameters its action takes, and
    /// `mods`, `scale`, `any_app` and `enabled` only when they aren't
    /// their default.
    pub fn to_entry(&self) -> Map<String, Value> {
        let mut entry = Map::new();
        entry.insert("fingers".into(), Value::from(self.fingers));
        entry.insert("direction".into(), Value::from(self.direction.word()));
        entry.insert("action".into(), Value::from(self.action.word()));
        match &self.action {
            Action::Fullscreen { maximize } => {
                let mode = if *maximize { "maximize" } else { "fullscreen" };
                entry.insert("mode".into(), Value::from(mode));
            }
            Action::Float(mode) => {
                entry.insert("mode".into(), Value::from(mode.word()));
            }
            Action::Special(name) => {
                entry.insert("workspace".into(), Value::from(name.as_str()));
            }
            Action::Zoom { mode, level } => {
                entry.insert("mode".into(), Value::from(mode.word()));
                if let (Some(level), false) = (level, *mode == ZoomMode::Live) {
                    entry.insert("level".into(), serde_json::json!(level));
                }
            }
            Action::Shortcut(id) => {
                entry.insert("shortcut".into(), Value::from(id.as_str()));
            }
            Action::Page { forward } => {
                let target = if *forward { "forward" } else { "back" };
                entry.insert("target".into(), Value::from(target));
            }
            Action::Adjust(what) => {
                entry.insert("target".into(), Value::from(what.word()));
            }
            Action::Command(command) => {
                entry.insert("command".into(), Value::from(command.as_str()));
            }
            Action::Move
            | Action::Resize
            | Action::Close
            | Action::Workspace
            | Action::ScrollMove => {}
        }
        if !self.mods.is_empty() {
            entry.insert("mods".into(), Value::from(self.mods.text()));
        }
        if let Some(scale) = self.scale {
            entry.insert("scale".into(), serde_json::json!(scale));
        }
        if self.any_app {
            entry.insert("any_app".into(), Value::Bool(true));
        }
        if !self.enabled {
            entry.insert("enabled".into(), Value::Bool(false));
        }
        entry
    }
}

/// A text an entry may hold: 1 to `max` characters, none of them a
/// control character (the writer's literals refuse the same ones).
pub fn text_ok(text: &str, max: usize) -> bool {
    let count = text.chars().count();
    (1..=max).contains(&count) && !text.chars().any(char::is_control)
}

/// `<source>/<id>`: letters, digits, `_` and `-` on each side of one
/// slash, at most [`SHORTCUT_MAX`] bytes.
pub fn shortcut_shape(id: &str) -> bool {
    let word = |part: &str| {
        !part.is_empty()
            && part
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
    };
    id.len() <= SHORTCUT_MAX
        && id
            .split_once('/')
            .is_some_and(|(source, action)| word(source) && word(action))
}

/// Hyprnux's defaults: what `gestures` absent means, in the order the
/// base hands them to Hyprland (already [`sorted`]). They follow the axis of
/// the desktops (`vertical`: `lib/modes.lua`'s `M.vertical`, a
/// general Scrolling mode or the vertical desktops setting), as
/// `docs/gesture-vectors.json` has them (`defaults`, `defaults_vertical`):
///
/// - horizontal desktops: 3 fingers horizontal change desktop, 3 fingers
///   pinch toggle full screen, 4 fingers any way move the window; 3 fingers
///   vertical do nothing;
/// - vertical desktops: 3 fingers vertical change desktop, 3 fingers
///   horizontal scroll the columns of a scrolling workspace, the pinch and
///   the 4 fingers as above.
pub fn defaults(vertical: bool) -> Vec<Gesture> {
    let pinch = Gesture::new(3, Direction::Pinch, Action::Fullscreen { maximize: false });
    let drag = Gesture::new(4, Direction::Any, Action::Move);
    if vertical {
        vec![
            Gesture::new(3, Direction::Vertical, Action::Workspace),
            Gesture::new(3, Direction::Horizontal, Action::ScrollMove),
            pinch,
            drag,
        ]
    } else {
        vec![
            Gesture::new(3, Direction::Horizontal, Action::Workspace),
            pinch,
            drag,
        ]
    }
}

/// A key as a problem shows it: control characters as `?`, at most 60
/// bytes.
pub fn shown_key(key: &str) -> String {
    let text: String = key
        .chars()
        .map(|c| if c.is_control() { '?' } else { c })
        .collect();
    let mut end = text.len().min(60);
    while !text.is_char_boundary(end) {
        end -= 1;
    }
    text[..end].to_string()
}

/// What is wrong with an entry, or only noted about it. [`Issue::text`]
/// is the base's wording (`docs/gesture-vectors.json`).
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Issue {
    /// The entry isn't a table.
    NotATable,
    /// A field the entry needs is absent.
    Missing(&'static str),
    Fingers,
    /// Two fingers on a swipe.
    TwoFingers,
    Direction,
    Action,
    /// `workspace` or `adjust` on a direction that isn't an axis.
    AxisOnly(&'static str),
    /// The live zoom on a swipe.
    LiveNeedsPinch,
    /// A mode this action (`fullscreen`, `float`, `zoom`) doesn't have.
    Mode(&'static str),
    Level,
    Workspace,
    Shortcut,
    /// A shortcut this session doesn't have.
    ShortcutUnknown(String),
    /// A target this action (`page`, `adjust`) doesn't have.
    Target(&'static str),
    Command,
    Mods,
    Scale,
    AnyApp,
    Enabled,
    /// A key no entry has: noted, left out.
    UnknownKey(String),
    /// A parameter the action doesn't take: noted, left out.
    Unused {
        key: &'static str,
        action: &'static str,
    },
}

impl Issue {
    /// Whether the entry is skipped (an unknown or unused key is only
    /// noted).
    pub fn skips(&self) -> bool {
        !matches!(self, Self::UnknownKey(_) | Self::Unused { .. })
    }

    /// The entry's key it is about.
    pub fn field(&self) -> &str {
        match self {
            Self::NotATable => "",
            Self::Missing(field) => field,
            Self::Fingers | Self::TwoFingers => "fingers",
            Self::Direction | Self::AxisOnly(_) | Self::LiveNeedsPinch => "direction",
            Self::Action => "action",
            Self::Mode(_) => "mode",
            Self::Level => "level",
            Self::Workspace => "workspace",
            Self::Shortcut | Self::ShortcutUnknown(_) => "shortcut",
            Self::Target(_) => "target",
            Self::Command => "command",
            Self::Mods => "mods",
            Self::Scale => "scale",
            Self::AnyApp => "any_app",
            Self::Enabled => "enabled",
            Self::UnknownKey(key) => key,
            Self::Unused { key, .. } => key,
        }
    }

    /// Its place in the report: the noted keys first, by name, then the
    /// fields in [`ENTRY_KEYS`] order.
    fn order(&self) -> (usize, String) {
        match self {
            Self::UnknownKey(_) | Self::Unused { .. } => (0, self.field().to_string()),
            other => (
                1 + ENTRY_KEYS
                    .iter()
                    .position(|key| *key == other.field())
                    .unwrap_or(0),
                String::new(),
            ),
        }
    }

    /// What is wrong, in the base's words, without the entry's place.
    pub fn plain(&self) -> String {
        match self {
            Self::NotATable => "expected a table { fingers, direction, action, ... }".into(),
            Self::Missing(_) => "missing".into(),
            Self::Fingers => "expected 3, 4 or 5 (2 with a pinch)".into(),
            Self::TwoFingers => "2 fingers only with a pinch direction".into(),
            Self::Direction => "expected up, down, left, right, horizontal, vertical, any, \
                                pinch_close, pinch_open or pinch"
                .into(),
            Self::Action => "expected move, resize, fullscreen, float, close, workspace, \
                             special, scroll_move, zoom, shortcut, page, adjust or command"
                .into(),
            Self::AxisOnly(action) => format!("{action} needs horizontal or vertical"),
            Self::LiveNeedsPinch => "zoom live needs a pinch direction".into(),
            Self::Mode("fullscreen") => "expected fullscreen or maximize".into(),
            Self::Mode("float") => "expected toggle, float or tile".into(),
            Self::Mode(_) => "expected toggle, mult or live".into(),
            Self::Level => "expected a number from 1.1 to 10".into(),
            Self::Workspace => {
                "expected a name of 1 to 64 characters, without control characters".into()
            }
            Self::Shortcut => "expected a shortcut \"<source>/<id>\"".into(),
            Self::ShortcutUnknown(id) => {
                format!("no shortcut '{}' in this session", shown_key(id))
            }
            Self::Target("page") => "expected back or forward".into(),
            Self::Target(_) => "expected volume or brightness".into(),
            Self::Command => {
                "expected a command of 1 to 512 characters, without control characters".into()
            }
            Self::Mods => "expected SUPER, CTRL, ALT or SHIFT, each once, one space apart".into(),
            Self::Scale => "expected a number from 0.5 to 2".into(),
            Self::AnyApp | Self::Enabled => "expected true or false".into(),
            Self::UnknownKey(_) => "unknown key".into(),
            Self::Unused { action, .. } => format!("not used by {action}"),
        }
    }

    /// The problem in the base's words, for the entry at place `at`
    /// (1-based).
    pub fn text(&self, at: usize) -> String {
        match self {
            Self::UnknownKey(key) => {
                format!("unknown key 'gestures[{at}].{}' ignored", shown_key(key))
            }
            Self::Unused { key, .. } => {
                format!("gestures[{at}].{key}: {}; ignored", self.plain())
            }
            Self::NotATable => format!("gestures[{at}]: {}; skipped", self.plain()),
            other => format!(
                "gestures[{at}].{}: {}; skipped",
                other.field(),
                other.plain()
            ),
        }
    }
}

/// A whole number (`3`, `3.0`).
fn whole(value: &Value) -> Option<i64> {
    let number = value.as_f64()?;
    (number.fract() == 0.0 && number.is_finite()).then_some(number as i64)
}

/// A value as a Lua table: an object, or a list (`{}` is both).
fn as_table(value: &Value) -> Option<Map<String, Value>> {
    match value {
        Value::Object(map) => Some(map.clone()),
        Value::Array(items) => Some(
            items
                .iter()
                .enumerate()
                .map(|(at, item)| ((at + 1).to_string(), item.clone()))
                .collect(),
        ),
        _ => None,
    }
}

/// Whether this session has a shortcut; `None`: not known, any
/// well-formed one is taken.
pub type Known<'a> = Option<&'a dyn Fn(&str) -> bool>;

/// Renames a removed shortcut ([`REMOVED_SHORTCUTS`]) in the file entry
/// `entry` to its successor, without a word, whether or not the catalog
/// still has it: the base does it before it reads the entry.
fn rename_removed_shortcut(entry: &mut Map<String, Value>) {
    let Some(Value::String(id)) = entry.get_mut("shortcut") else {
        return;
    };
    if let Some((_, successor)) = REMOVED_SHORTCUTS.iter().find(|(removed, _)| removed == id) {
        *id = (*successor).to_string();
    }
}

/// The file entry `value` as it is read: a removed shortcut under its
/// successor's name ([`REMOVED_SHORTCUTS`]), the rest as it is.
pub fn current_entry(value: &Value) -> Value {
    match value {
        Value::Object(entry) => {
            let mut entry = entry.clone();
            rename_removed_shortcut(&mut entry);
            Value::Object(entry)
        }
        other => other.clone(),
    }
}

/// Reads one entry of the `gestures` list. `Ok` with what was only noted
/// about it, or every issue, in the base's order, the noted ones
/// included. A removed shortcut is read as its successor first
/// ([`REMOVED_SHORTCUTS`]), before the catalog is asked.
pub fn parse_entry(value: &Value, known: Known) -> Result<(Gesture, Vec<Issue>), Vec<Issue>> {
    let mut entry = as_table(value).ok_or_else(|| vec![Issue::NotATable])?;
    rename_removed_shortcut(&mut entry);
    let mut issues = Vec::new();
    let text = |key: &str| entry.get(key).and_then(Value::as_str);

    let direction = match entry.get("direction") {
        None => {
            issues.push(Issue::Missing("direction"));
            None
        }
        Some(_) => {
            let direction = text("direction").and_then(Direction::from_word);
            if direction.is_none() {
                issues.push(Issue::Direction);
            }
            direction
        }
    };
    let fingers = match entry.get("fingers") {
        None => {
            issues.push(Issue::Missing("fingers"));
            None
        }
        Some(value) => match whole(value).filter(|n| (2..=5).contains(n)) {
            None => {
                issues.push(Issue::Fingers);
                None
            }
            Some(2) if direction.is_some_and(|d| !d.is_pinch()) => {
                issues.push(Issue::TwoFingers);
                None
            }
            Some(n) => u8::try_from(n).ok(),
        },
    };
    let word = match entry.get("action") {
        None => {
            issues.push(Issue::Missing("action"));
            None
        }
        Some(_) => {
            let word = text("action").and_then(|w| ACTION_WORDS.into_iter().find(|k| *k == w));
            if word.is_none() {
                issues.push(Issue::Action);
            }
            word
        }
    };
    let action = word.and_then(|word| read_action(word, &entry, direction, known, &mut issues));
    if let Some(word) = word {
        let takes = parameters_of(word);
        for key in PARAMETERS {
            if entry.contains_key(key) && !takes.contains(&key) {
                issues.push(Issue::Unused { key, action: word });
            }
        }
    }
    let mods = match entry.get("mods") {
        None => Some(Mods::NONE),
        Some(mods) => {
            let mods = mods.as_str().and_then(Mods::parse);
            if mods.is_none() {
                issues.push(Issue::Mods);
            }
            mods
        }
    };
    let scale = match entry.get("scale") {
        None => Some(None),
        Some(scale) => match scale
            .as_f64()
            .filter(|s| (SCALE_MIN..=SCALE_MAX).contains(s))
        {
            Some(scale) => Some(Some(scale)),
            None => {
                issues.push(Issue::Scale);
                None
            }
        },
    };
    let mut flag = |key: &str, issue: Issue, default: bool| match entry.get(key) {
        None => Some(default),
        Some(Value::Bool(on)) => Some(*on),
        Some(_) => {
            issues.push(issue);
            None
        }
    };
    let any_app = flag("any_app", Issue::AnyApp, false);
    let enabled = flag("enabled", Issue::Enabled, true);
    issues.extend(
        entry
            .keys()
            .filter(|key| !ENTRY_KEYS.contains(&key.as_str()))
            .map(|key| Issue::UnknownKey(key.clone())),
    );
    issues.sort_by_key(Issue::order);
    match (fingers, direction, action, mods, scale, any_app, enabled) {
        (
            Some(fingers),
            Some(direction),
            Some(action),
            Some(mods),
            Some(scale),
            Some(any_app),
            Some(enabled),
        ) if !issues.iter().any(Issue::skips) => Ok((
            Gesture {
                fingers,
                direction,
                action,
                mods,
                scale,
                any_app,
                enabled,
            },
            issues,
        )),
        _ => Err(issues),
    }
}

/// The action `word` with its parameters; what is wrong goes to
/// `issues`.
fn read_action(
    word: &'static str,
    entry: &Map<String, Value>,
    direction: Option<Direction>,
    known: Known,
    issues: &mut Vec<Issue>,
) -> Option<Action> {
    let text = |key: &str| entry.get(key).and_then(Value::as_str);
    let axis_only = || direction.is_some_and(|d| !d.is_axis());
    let action = match word {
        "move" => Ok(Action::Move),
        "resize" => Ok(Action::Resize),
        "close" => Ok(Action::Close),
        "scroll_move" => Ok(Action::ScrollMove),
        "workspace" if axis_only() => Err(Issue::AxisOnly("workspace")),
        "workspace" => Ok(Action::Workspace),
        "fullscreen" => match entry.get("mode").map(Value::as_str) {
            None | Some(Some("fullscreen")) => Ok(Action::Fullscreen { maximize: false }),
            Some(Some("maximize")) => Ok(Action::Fullscreen { maximize: true }),
            _ => Err(Issue::Mode("fullscreen")),
        },
        "float" => match entry.get("mode") {
            None => Ok(Action::Float(FloatMode::Toggle)),
            Some(mode) => mode
                .as_str()
                .and_then(FloatMode::from_word)
                .map(Action::Float)
                .ok_or(Issue::Mode("float")),
        },
        "special" => match entry.get("workspace") {
            None => Err(Issue::Missing("workspace")),
            Some(_) => text("workspace")
                .filter(|name| text_ok(name, WORKSPACE_MAX))
                .map(|name| Action::Special(name.to_string()))
                .ok_or(Issue::Workspace),
        },
        "zoom" => read_zoom(entry, direction),
        "shortcut" => match entry.get("shortcut") {
            None => Err(Issue::Missing("shortcut")),
            Some(_) => match text("shortcut").filter(|id| shortcut_shape(id)) {
                None => Err(Issue::Shortcut),
                Some(id) if known.is_some_and(|known| !known(id)) => {
                    Err(Issue::ShortcutUnknown(id.to_string()))
                }
                Some(id) => Ok(Action::Shortcut(id.to_string())),
            },
        },
        "page" => match entry.get("target") {
            None => Err(Issue::Missing("target")),
            Some(_) => match text("target") {
                Some("back") => Ok(Action::Page { forward: false }),
                Some("forward") => Ok(Action::Page { forward: true }),
                _ => Err(Issue::Target("page")),
            },
        },
        "adjust" => {
            let adjust = match entry.get("target") {
                None => Err(Issue::Missing("target")),
                Some(_) => match text("target") {
                    Some("volume") => Ok(Adjust::Volume),
                    Some("brightness") => Ok(Adjust::Brightness),
                    _ => Err(Issue::Target("adjust")),
                },
            };
            match adjust {
                Ok(_) if axis_only() => {
                    issues.push(Issue::AxisOnly("adjust"));
                    return None;
                }
                Ok(adjust) => Ok(Action::Adjust(adjust)),
                Err(issue) => {
                    // The direction is checked whatever the target.
                    if axis_only() {
                        issues.push(Issue::AxisOnly("adjust"));
                    }
                    Err(issue)
                }
            }
        }
        "command" => match entry.get("command") {
            None => Err(Issue::Missing("command")),
            Some(_) => text("command")
                .filter(|command| text_ok(command, COMMAND_MAX))
                .map(|command| Action::Command(command.to_string()))
                .ok_or(Issue::Command),
        },
        _ => Err(Issue::Action),
    };
    match action {
        Ok(action) => Some(action),
        Err(issue) => {
            issues.push(issue);
            None
        }
    }
}

/// The zoom with its mode and level.
fn read_zoom(entry: &Map<String, Value>, direction: Option<Direction>) -> Result<Action, Issue> {
    let mode = match entry.get("mode") {
        None => ZoomMode::Toggle,
        Some(mode) => mode
            .as_str()
            .and_then(ZoomMode::from_word)
            .ok_or(Issue::Mode("zoom"))?,
    };
    if mode == ZoomMode::Live {
        if direction.is_some_and(|d| !d.is_pinch()) {
            return Err(Issue::LiveNeedsPinch);
        }
        return Ok(Action::Zoom { mode, level: None });
    }
    match entry.get("level") {
        None => Err(Issue::Missing("level")),
        Some(level) => level
            .as_f64()
            .filter(|level| (LEVEL_MIN..=LEVEL_MAX).contains(level))
            .map(|level| Action::Zoom {
                mode,
                level: Some(level),
            })
            .ok_or(Issue::Level),
    }
}

/// What an option beside the list holds.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum OptionKind {
    Bool,
    Whole { min: i64, max: i64 },
    Number { min: f64, max: f64 },
}

#[cfg(test)]
impl OptionKind {
    /// `value` when this option takes it, as Hyprland gets it.
    pub fn accept(self, value: &Value) -> Option<Value> {
        match self {
            Self::Bool => value.as_bool().map(Value::Bool),
            Self::Whole { min, max } => whole(value)
                .filter(|n| (min..=max).contains(n))
                .map(Value::from),
            Self::Number { min, max } => value
                .as_f64()
                .filter(|n| (min..=max).contains(n))
                .map(|n| serde_json::json!(n)),
        }
    }

    fn expected(self) -> String {
        match self {
            Self::Bool => "expected true or false".into(),
            Self::Whole { min, max } => format!("expected a whole number from {min} to {max}"),
            Self::Number { min, max } => format!("expected a number from {min} to {max}"),
        }
    }
}

/// An option beside the list: its path in the file, Hyprland's name, what
/// it holds, and Hyprnux's value when the base always sends one.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct OptionSpec {
    pub path: &'static str,
    pub hypr: &'static str,
    pub kind: OptionKind,
    /// Sent when the file has none; `None`: sent only from the file.
    pub hyprnux: Option<f64>,
}

const fn option(
    path: &'static str,
    hypr: &'static str,
    kind: OptionKind,
    hyprnux: Option<f64>,
) -> OptionSpec {
    OptionSpec {
        path,
        hypr,
        kind,
        hyprnux,
    }
}

/// The options, by section, each section's keys sorted (the report's
/// order).
pub const OPTION_SPECS: [OptionSpec; 14] = [
    option(
        "swipe.cancel_ratio",
        "gestures.workspace_swipe_cancel_ratio",
        OptionKind::Number { min: 0.0, max: 1.0 },
        Some(0.2),
    ),
    option(
        "swipe.create_new",
        "gestures.workspace_swipe_create_new",
        OptionKind::Bool,
        Some(1.0),
    ),
    option(
        "swipe.direction_lock",
        "gestures.workspace_swipe_direction_lock",
        OptionKind::Bool,
        Some(1.0),
    ),
    option(
        "swipe.direction_lock_threshold",
        "gestures.workspace_swipe_direction_lock_threshold",
        OptionKind::Whole { min: 0, max: 200 },
        Some(10.0),
    ),
    option(
        "swipe.distance",
        "gestures.workspace_swipe_distance",
        OptionKind::Whole { min: 0, max: 2000 },
        Some(700.0),
    ),
    option(
        "swipe.forever",
        "gestures.workspace_swipe_forever",
        OptionKind::Bool,
        None,
    ),
    option(
        "swipe.invert",
        "gestures.workspace_swipe_invert",
        OptionKind::Bool,
        None,
    ),
    option(
        "swipe.min_speed_to_force",
        "gestures.workspace_swipe_min_speed_to_force",
        OptionKind::Whole { min: 0, max: 200 },
        Some(5.0),
    ),
    option(
        "swipe.use_r",
        "gestures.workspace_swipe_use_r",
        OptionKind::Bool,
        None,
    ),
    option(
        "touch.enabled",
        "gestures.workspace_swipe_touch",
        OptionKind::Bool,
        None,
    ),
    option(
        "touch.invert",
        "gestures.workspace_swipe_touch_invert",
        OptionKind::Bool,
        None,
    ),
    option(
        "close_max_timeout",
        "gestures.close_max_timeout",
        OptionKind::Whole { min: 10, max: 2000 },
        None,
    ),
    option(
        "scrolling.snap_cursor",
        "gestures.scrolling.move_snap_cursor",
        OptionKind::Bool,
        None,
    ),
    option(
        "scrolling.snap_to_grid",
        "gestures.scrolling.move_snap_to_grid",
        OptionKind::Bool,
        None,
    ),
];

/// What the base makes of a `gestures.lua` table.
#[cfg(test)]
#[derive(Debug, Clone, PartialEq, Default)]
pub struct Reading {
    /// What it hands `hl.gesture`, in order: enabled entries only.
    pub emitted: Vec<Gesture>,
    /// The place in the file's list (1-based) of each one emitted; empty
    /// when the defaults apply.
    pub places: Vec<usize>,
    /// The options it sends, by Hyprland's name, sorted.
    pub options: Vec<(&'static str, Value)>,
    /// What it reports, in order.
    pub problems: Vec<String>,
}

/// The base's sort: stable, by [`Direction::rank`].
pub fn sorted(list: &[Gesture]) -> Vec<Gesture> {
    let mut list = list.to_vec();
    list.sort_by_key(|gesture| gesture.direction.rank());
    list
}

/// The defaults of the desktops' axis `vertical` whose shortcut this session
/// has, sorted (one it lacks is left out without a word; none of the
/// defaults runs a shortcut today, since the launcher swipe went).
pub fn defaults_known(known: Known, vertical: bool) -> Vec<Gesture> {
    let kept: Vec<Gesture> = defaults(vertical)
        .into_iter()
        .filter(|gesture| match (&gesture.action, known) {
            (Action::Shortcut(id), Some(known)) => known(id),
            _ => true,
        })
        .collect();
    sorted(&kept)
}

/// The options the file's `table` sets, with Hyprnux's own; what is wrong
/// goes to `problems`.
#[cfg(test)]
fn read_options(
    table: &Map<String, Value>,
    problems: &mut Vec<String>,
) -> Vec<(&'static str, Value)> {
    let mut sent: Vec<(&'static str, Value)> = Vec::new();
    let mut take = |spec: &OptionSpec, value: &Value, problems: &mut Vec<String>| match spec
        .kind
        .accept(value)
    {
        Some(value) => sent.push((spec.hypr, value)),
        None => problems.push(format!("{}: {}", spec.path, spec.kind.expected())),
    };
    for section in ["swipe", "touch", "close_max_timeout", "scrolling"] {
        let Some(value) = table.get(section) else {
            continue;
        };
        if let Some(spec) = OPTION_SPECS.iter().find(|spec| spec.path == section) {
            take(spec, value, problems);
            continue;
        }
        let Some(fields) = as_table(value) else {
            problems.push(format!("{section}: expected a table"));
            continue;
        };
        let mut keys: Vec<&String> = fields.keys().collect();
        keys.sort();
        for key in keys {
            let path = format!("{section}.{key}");
            match OPTION_SPECS.iter().find(|spec| spec.path == path) {
                Some(spec) => take(spec, &fields[key], problems),
                None => problems.push(format!("unknown key '{}' ignored", shown_key(&path))),
            }
        }
    }
    for spec in &OPTION_SPECS {
        let Some(value) = spec.hyprnux else {
            continue;
        };
        if sent.iter().any(|(hypr, _)| *hypr == spec.hypr) {
            continue;
        }
        let value = match spec.kind {
            OptionKind::Bool => Value::Bool(value != 0.0),
            OptionKind::Whole { .. } => Value::from(value as i64),
            OptionKind::Number { .. } => serde_json::json!(value),
        };
        sent.push((spec.hypr, value));
    }
    sent.sort_by_key(|(hypr, _)| *hypr);
    sent
}

/// Reads the table `file` holds (as JSON; `None`: no file) the way the
/// base does (see the module doc), the defaults being those of the
/// desktops' axis `vertical`.
#[cfg(test)]
pub fn read_file(file: Option<&Value>, known: Known, vertical: bool) -> Reading {
    let mut reading = Reading::default();
    let fallback = |mut reading: Reading| {
        reading.emitted = defaults_known(known, vertical);
        reading.options = read_options(&Map::new(), &mut Vec::new());
        reading
    };
    let Some(file) = file else {
        return fallback(reading);
    };
    let Some(table) = as_table(file) else {
        reading
            .problems
            .push("version: expected 1; the default gestures apply".into());
        return fallback(reading);
    };
    let mut unknown: Vec<&String> = table
        .keys()
        .filter(|key| !FILE_KEYS.contains(&key.as_str()))
        .collect();
    unknown.sort();
    reading.problems.extend(
        unknown
            .into_iter()
            .map(|key| format!("unknown key '{}' ignored", shown_key(key))),
    );
    if table.get("version").and_then(whole) != Some(VERSION as i64) {
        reading
            .problems
            .push("version: expected 1; the default gestures apply".into());
        return fallback(reading);
    }
    let entries = match table.get("gestures") {
        None => None,
        Some(Value::Array(entries)) => Some(entries.clone()),
        Some(Value::Object(map)) if map.is_empty() => Some(Vec::new()),
        Some(_) => {
            reading
                .problems
                .push("gestures: expected a list; the default gestures apply".into());
            None
        }
    };
    match entries {
        None => reading.emitted = defaults_known(known, vertical),
        Some(entries) => {
            let mut kept = Vec::new();
            for (at, value) in entries.iter().enumerate() {
                let issues = match parse_entry(value, known) {
                    Ok((gesture, noted)) => {
                        if gesture.enabled {
                            kept.push((at + 1, gesture));
                        }
                        noted
                    }
                    Err(issues) => issues,
                };
                reading
                    .problems
                    .extend(issues.iter().map(|issue| issue.text(at + 1)));
            }
            kept.sort_by_key(|(_, gesture)| gesture.direction.rank());
            let mut seen: Vec<((u8, Direction, Mods), usize)> = Vec::new();
            for (at, gesture) in kept {
                if let Some((_, first)) = seen.iter().find(|(slot, _)| *slot == gesture.slot()) {
                    reading.problems.push(format!(
                        "gestures[{at}]: same fingers, direction and modifiers as \
                         gestures[{first}]; removed"
                    ));
                    continue;
                }
                seen.push((gesture.slot(), at));
                reading.places.push(at);
                reading.emitted.push(gesture);
            }
        }
    }
    reading.options = read_options(&table, &mut reading.problems);
    reading
}
/// Which drag the touchpad does with several fingers, and whether tap is
/// on: what some conflicts depend on.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Touchpad {
    /// `0`: none; `1`: three fingers; `2`: four (`touchpad.drag_3fg`).
    pub drag: u8,
    pub tap_to_click: bool,
}

impl Default for Touchpad {
    fn default() -> Self {
        Self {
            drag: 0,
            tap_to_click: true,
        }
    }
}

impl Touchpad {
    /// The fingers dragging takes, if any.
    pub fn drag_fingers(self) -> Option<u8> {
        match self.drag {
            1 => Some(3),
            2 => Some(4),
            _ => None,
        }
    }
}

/// What the page says about one gesture of a list.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Conflict {
    /// An earlier enabled gesture has the same fingers, direction and
    /// modifiers: Hyprland refuses this one.
    Duplicate,
    /// The directions it covers are all taken by more precise gestures.
    NeverFires,
    /// A pinch at the fingers dragging takes, with tap off: libinput
    /// doesn't recognize it.
    PinchTapOff,
    /// A swipe at the fingers dragging takes: it only works when started
    /// at once.
    DragStartsIt,
    /// A two-finger pinch: the app under the pointer gets it too.
    AppGetsPinch,
}

impl Conflict {
    /// An error: the file isn't written while it holds one.
    pub fn blocks(&self) -> bool {
        *self == Self::Duplicate
    }
}

/// The conflicts of each gesture of `list` (in its order), with the
/// touchpad's settings `touchpad`. A disabled gesture has none and takes
/// no part.
pub fn conflicts(list: &[Gesture], touchpad: Touchpad) -> Vec<Vec<Conflict>> {
    list.iter()
        .enumerate()
        .map(|(at, gesture)| {
            if !gesture.enabled {
                return Vec::new();
            }
            let mut found = Vec::new();
            let peers = || {
                list.iter().enumerate().filter(move |(other, peer)| {
                    *other != at
                        && peer.enabled
                        && peer.fingers == gesture.fingers
                        && peer.mods == gesture.mods
                })
            };
            if peers().any(|(other, peer)| other < at && peer.direction == gesture.direction) {
                found.push(Conflict::Duplicate);
            } else if gesture.direction.rank() > 0
                && gesture.direction.covers().iter().all(|single| {
                    peers().any(|(_, peer)| {
                        peer.direction.rank() < gesture.direction.rank()
                            && peer.direction.covers().contains(single)
                    })
                })
            {
                found.push(Conflict::NeverFires);
            }
            let dragged = touchpad.drag_fingers() == Some(gesture.fingers);
            if dragged && gesture.direction.is_pinch() && !touchpad.tap_to_click {
                found.push(Conflict::PinchTapOff);
            }
            if dragged && !gesture.direction.is_pinch() {
                found.push(Conflict::DragStartsIt);
            }
            if gesture.fingers == 2 && gesture.direction.is_pinch() {
                found.push(Conflict::AppGetsPinch);
            }
            found
        })
        .collect()
}

/// Whether `candidate` would take the slot of an enabled gesture of
/// `list` other than the one at `except`.
pub fn taken(list: &[Gesture], candidate: (u8, Direction, Mods), except: Option<usize>) -> bool {
    list.iter()
        .enumerate()
        .any(|(at, gesture)| Some(at) != except && gesture.enabled && gesture.slot() == candidate)
}

/// The first direction of the same kind as the gesture at `at` that no
/// other enabled gesture takes with its fingers and modifiers.
pub fn free_direction(list: &[Gesture], at: usize) -> Option<Direction> {
    let gesture = list.get(at)?;
    gesture
        .direction
        .siblings()
        .iter()
        .copied()
        .filter(|direction| *direction != gesture.direction)
        .filter(|direction| {
            !matches!(gesture.action, Action::Workspace | Action::Adjust(_)) || direction.is_axis()
        })
        .find(|direction| !taken(list, (gesture.fingers, *direction, gesture.mods), Some(at)))
}
