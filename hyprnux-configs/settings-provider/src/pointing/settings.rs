//! The settings of the Mouse, Touchpad and Pointer pages: the `hyprland`
//! store's keys under [`STORE_PREFIX`], each with its kind and bounds, its
//! Hyprnux default, the page that shows it, and the Hyprland options a
//! person's own config sets the same thing with. This table is the one
//! place the Rust side names a key: a setting's id is both its store key
//! under `input.` and its key in `input.lua` (`mouse.speed` is
//! `input.mouse.speed` in the store and `mouse = { speed = … }` in the
//! file).
//!
//! The mouse's settings are Hyprland's global `input` options; the
//! touchpad's go into one generated device block per touchpad (the
//! consumer of `input.lua` emits them), so the two are set apart. The
//! pointer's settings (`pointer.*`, `cursor.*`) are for every pointing
//! device.
//!
//! TRANSITIONAL until Settings drops its copy: Settings keeps a
//! reduced copy, `src/hyprland_input/pointing_source/settings.rs`
//! (no `in_file`); the twins contract goes red when the two
//! diverge.

use serde_json::Value;

use super::curve::{self, Device, Profile, HANDLES};

/// The `hyprland` store's object the settings live under: a setting's
/// store key is `input.<id>` (`input.mouse.speed`).
pub const STORE_PREFIX: &str = "input";

/// What a setting holds, and the bounds `input.lua`'s consumer checks.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Kind {
    Bool,
    /// A number from `min` to `max`, both included, kept at a thousandth.
    Number {
        min: f64,
        max: f64,
    },
    /// A whole number from `min` to `max`.
    Integer {
        min: i64,
        max: i64,
    },
    /// One of these words.
    Choice(&'static [&'static str]),
    /// A screen's name: 1 to 64 characters, no control character.
    Name,
    /// An acceleration: its store key holds `profile` (one of
    /// [`Profile`]'s words) and the editor's `curve` (its five handles);
    /// the file holds the profile and, for a curve, the curve computed for
    /// the device ([`curve::file_curve`]).
    Acceleration(Device),
    /// Measured touchpad resolutions: a touchpad's name ([`is_device_name`])
    /// to its units per mm, within [`curve::RESOLUTION_RANGE`].
    Resolutions,
}

/// A setting's default.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Default {
    Bool(bool),
    Number(f64),
    Text(&'static str),
    /// Nothing: the consumer decides (a dpi the device says, Hyprland's
    /// own screen, no measurement yet).
    Absent,
}

/// How a held value is written in `input.lua`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum InFile {
    /// As held.
    AsIs,
    /// The touchpad's primary button: `"mouse"` (as the mouse) leaves the
    /// key out, `"left"` is `false`, `"right"` is `true`.
    FollowsMouse,
}

/// How a Hyprland option's value stands for a setting's (for reading
/// `defaults/input.lua` and Hyprland's own defaults).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Translate {
    Same,
    /// `follow_mouse`: 1 is `"hover"`, 2 `"click"`.
    FollowMouse,
    /// A boolean option that says the opposite (`no_warps`).
    Inverted,
    /// `accel_profile`: `""` and `"adaptive"` are Standard, `"flat"` None.
    AccelProfile,
    /// `scroll_points`: none is no wheel acceleration.
    ScrollPoints,
    /// `clickfinger_behavior`: `true` is `"two_fingers"`, `false` `"corner"`.
    SecondaryClick,
    /// `tap_button_map`: `""` and `"lrm"` are `"secondary"`, `"lmr"` `"middle"`.
    TapButtonMap,
    /// `scroll_button`: 0 is `"none"` (with `scroll_method` unset).
    ScrollButton,
}

/// The Hyprland option a setting is, for the defaults test: the option,
/// how its value reads, and Hyprland's own default as the setting's value.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Hypr {
    /// `(table, field)`: `("input", "sensitivity")` is `input.sensitivity`,
    /// `("touchpad", "tap_to_click")` is `input.touchpad.tap_to_click`,
    /// `("cursor", "no_warps")` is `cursor.no_warps`.
    pub option: (&'static str, &'static str),
    pub translate: Translate,
    pub builtin: Default,
}

/// One setting of the pages.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Setting {
    /// Its key under [`STORE_PREFIX`] in the store and in `input.lua`
    /// (`<table>.<field>`), and the `pointing` source's `custom.<id>` key.
    pub id: &'static str,
    pub kind: Kind,
    pub in_file: InFile,
    /// Hyprnux's default: what Hyprland runs with while `input.lua` doesn't
    /// hold the key (the base's `defaults/input.lua`, else Hyprland's own).
    /// Each page's control for it has this `default` (a test reads both).
    pub default: Default,
    /// The page that shows it (`None`: a key of the contract another page
    /// sets later).
    pub page: Option<&'static str>,
    /// The Hyprland option it is, when there is one global option for it.
    pub hypr: Option<Hypr>,
    /// Every Hyprland option a person's own config can set the same thing
    /// with: the custom.lua notice names the file that sets one.
    pub options: &'static [(&'static str, &'static str)],
}

pub const FOCUS: [&str; 2] = ["hover", "click"];
pub const SCROLL_BUTTON: [&str; 4] = ["none", "middle", "back", "forward"];
pub const FOLLOWS_MOUSE: [&str; 3] = ["mouse", "left", "right"];
pub const SECONDARY_CLICK: [&str; 2] = ["two_fingers", "corner"];
pub const TAP_BUTTON_MAP: [&str; 2] = ["secondary", "middle"];
pub const SCROLL_METHOD: [&str; 2] = ["two_fingers", "edge"];

const fn hypr(
    table: &'static str,
    field: &'static str,
    translate: Translate,
    builtin: Default,
) -> Option<Hypr> {
    Some(Hypr {
        option: (table, field),
        translate,
        builtin,
    })
}

/// Every setting, in the order `input.lua` writes them.
pub const SETTINGS: [Setting; 42] = [
    Setting {
        id: "pointer.focus",
        kind: Kind::Choice(&FOCUS),
        in_file: InFile::AsIs,
        default: Default::Text("hover"),
        page: Some("pointer"),
        hypr: hypr(
            "input",
            "follow_mouse",
            Translate::FollowMouse,
            Default::Text("hover"),
        ),
        options: &[("input", "follow_mouse")],
    },
    Setting {
        id: "pointer.focus_threshold",
        kind: Kind::Number {
            min: 0.0,
            max: 100.0,
        },
        in_file: InFile::AsIs,
        default: Default::Number(0.0),
        page: Some("pointer"),
        hypr: hypr(
            "input",
            "follow_mouse_threshold",
            Translate::Same,
            Default::Number(0.0),
        ),
        options: &[("input", "follow_mouse_threshold")],
    },
    Setting {
        id: "pointer.refocus",
        kind: Kind::Bool,
        in_file: InFile::AsIs,
        default: Default::Bool(true),
        page: Some("pointer"),
        hypr: hypr(
            "input",
            "mouse_refocus",
            Translate::Same,
            Default::Bool(true),
        ),
        options: &[("input", "mouse_refocus")],
    },
    Setting {
        id: "pointer.warp",
        kind: Kind::Bool,
        in_file: InFile::AsIs,
        default: Default::Bool(true),
        page: Some("pointer"),
        hypr: hypr(
            "cursor",
            "no_warps",
            Translate::Inverted,
            Default::Bool(true),
        ),
        options: &[("cursor", "no_warps")],
    },
    Setting {
        id: "pointer.warp_remember",
        kind: Kind::Bool,
        in_file: InFile::AsIs,
        default: Default::Bool(false),
        page: Some("pointer"),
        hypr: hypr(
            "cursor",
            "persistent_warps",
            Translate::Same,
            Default::Bool(false),
        ),
        options: &[("cursor", "persistent_warps")],
    },
    Setting {
        id: "pointer.warp_back",
        kind: Kind::Bool,
        in_file: InFile::AsIs,
        default: Default::Bool(false),
        page: Some("pointer"),
        hypr: hypr(
            "cursor",
            "warp_back_after_non_mouse_input",
            Translate::Same,
            Default::Bool(false),
        ),
        options: &[("cursor", "warp_back_after_non_mouse_input")],
    },
    Setting {
        id: "pointer.warp_on_workspace",
        kind: Kind::Integer { min: 0, max: 2 },
        in_file: InFile::AsIs,
        default: Default::Number(0.0),
        page: Some("pointer"),
        hypr: hypr(
            "cursor",
            "warp_on_change_workspace",
            Translate::Same,
            Default::Number(0.0),
        ),
        options: &[("cursor", "warp_on_change_workspace")],
    },
    Setting {
        id: "pointer.warp_on_special",
        kind: Kind::Integer { min: 0, max: 2 },
        in_file: InFile::AsIs,
        default: Default::Number(0.0),
        page: Some("pointer"),
        hypr: hypr(
            "cursor",
            "warp_on_toggle_special",
            Translate::Same,
            Default::Number(0.0),
        ),
        options: &[("cursor", "warp_on_toggle_special")],
    },
    Setting {
        id: "pointer.default_monitor",
        kind: Kind::Name,
        in_file: InFile::AsIs,
        default: Default::Absent,
        page: Some("pointer"),
        hypr: None,
        options: &[("cursor", "default_monitor")],
    },
    Setting {
        id: "pointer.hotspot_padding",
        kind: Kind::Integer { min: 0, max: 20 },
        in_file: InFile::AsIs,
        default: Default::Number(1.0),
        page: Some("pointer"),
        hypr: hypr(
            "cursor",
            "hotspot_padding",
            Translate::Same,
            Default::Number(0.0),
        ),
        options: &[("cursor", "hotspot_padding")],
    },
    Setting {
        id: "cursor.hide_after",
        kind: Kind::Number {
            min: 0.0,
            max: 20.0,
        },
        in_file: InFile::AsIs,
        default: Default::Number(0.0),
        page: Some("pointer"),
        hypr: hypr(
            "cursor",
            "inactive_timeout",
            Translate::Same,
            Default::Number(0.0),
        ),
        options: &[("cursor", "inactive_timeout")],
    },
    Setting {
        id: "cursor.hide_while_typing",
        kind: Kind::Bool,
        in_file: InFile::AsIs,
        default: Default::Bool(false),
        page: Some("pointer"),
        hypr: hypr(
            "cursor",
            "hide_on_key_press",
            Translate::Same,
            Default::Bool(false),
        ),
        options: &[("cursor", "hide_on_key_press")],
    },
    Setting {
        id: "cursor.hide_on_touch",
        kind: Kind::Bool,
        in_file: InFile::AsIs,
        default: Default::Bool(true),
        page: Some("pointer"),
        hypr: hypr(
            "cursor",
            "hide_on_touch",
            Translate::Same,
            Default::Bool(true),
        ),
        options: &[("cursor", "hide_on_touch")],
    },
    Setting {
        id: "cursor.hide_on_tablet",
        kind: Kind::Bool,
        in_file: InFile::AsIs,
        default: Default::Bool(false),
        page: Some("pointer"),
        hypr: hypr(
            "cursor",
            "hide_on_tablet",
            Translate::Same,
            Default::Bool(false),
        ),
        options: &[("cursor", "hide_on_tablet")],
    },
    Setting {
        id: "mouse.speed",
        kind: Kind::Number {
            min: -1.0,
            max: 1.0,
        },
        in_file: InFile::AsIs,
        default: Default::Number(0.0),
        page: Some("mouse"),
        hypr: hypr(
            "input",
            "sensitivity",
            Translate::Same,
            Default::Number(0.0),
        ),
        options: &[("input", "sensitivity")],
    },
    Setting {
        id: "mouse.acceleration",
        kind: Kind::Acceleration(Device::Mouse),
        in_file: InFile::AsIs,
        default: Default::Text("standard"),
        page: Some("mouse"),
        hypr: hypr(
            "input",
            "accel_profile",
            Translate::AccelProfile,
            Default::Text("standard"),
        ),
        options: &[("input", "accel_profile"), ("input", "force_no_accel")],
    },
    Setting {
        id: "mouse.dpi",
        kind: Kind::Integer {
            min: 100,
            max: 32000,
        },
        in_file: InFile::AsIs,
        default: Default::Absent,
        page: Some("mouse"),
        hypr: None,
        options: &[],
    },
    Setting {
        id: "mouse.wheel_acceleration",
        kind: Kind::Number { min: 0.0, max: 1.0 },
        in_file: InFile::AsIs,
        default: Default::Number(0.0),
        page: Some("mouse"),
        hypr: hypr(
            "input",
            "scroll_points",
            Translate::ScrollPoints,
            Default::Number(0.0),
        ),
        options: &[("input", "scroll_points")],
    },
    Setting {
        id: "mouse.natural_scroll",
        kind: Kind::Bool,
        in_file: InFile::AsIs,
        default: Default::Bool(false),
        page: Some("mouse"),
        hypr: hypr(
            "input",
            "natural_scroll",
            Translate::Same,
            Default::Bool(false),
        ),
        options: &[("input", "natural_scroll")],
    },
    Setting {
        id: "mouse.scroll_speed",
        kind: Kind::Number { min: 0.1, max: 2.0 },
        in_file: InFile::AsIs,
        default: Default::Number(1.0),
        page: Some("mouse"),
        hypr: hypr(
            "input",
            "scroll_factor",
            Translate::Same,
            Default::Number(1.0),
        ),
        options: &[("input", "scroll_factor")],
    },
    Setting {
        id: "mouse.scroll_button",
        kind: Kind::Choice(&SCROLL_BUTTON),
        in_file: InFile::AsIs,
        default: Default::Text("none"),
        page: Some("mouse"),
        hypr: hypr(
            "input",
            "scroll_button",
            Translate::ScrollButton,
            Default::Text("none"),
        ),
        options: &[("input", "scroll_method"), ("input", "scroll_button")],
    },
    Setting {
        id: "mouse.scroll_button_lock",
        kind: Kind::Bool,
        in_file: InFile::AsIs,
        default: Default::Bool(false),
        page: Some("mouse"),
        hypr: hypr(
            "input",
            "scroll_button_lock",
            Translate::Same,
            Default::Bool(false),
        ),
        options: &[("input", "scroll_button_lock")],
    },
    Setting {
        id: "mouse.discrete_scroll",
        kind: Kind::Integer { min: 0, max: 2 },
        in_file: InFile::AsIs,
        default: Default::Number(1.0),
        page: Some("mouse"),
        hypr: hypr(
            "input",
            "emulate_discrete_scroll",
            Translate::Same,
            Default::Number(1.0),
        ),
        options: &[("input", "emulate_discrete_scroll")],
    },
    Setting {
        id: "mouse.left_handed",
        kind: Kind::Bool,
        in_file: InFile::AsIs,
        default: Default::Bool(false),
        page: Some("mouse"),
        hypr: hypr(
            "input",
            "left_handed",
            Translate::Same,
            Default::Bool(false),
        ),
        options: &[("input", "left_handed")],
    },
    Setting {
        id: "mouse.middle_emulation",
        kind: Kind::Bool,
        in_file: InFile::AsIs,
        default: Default::Bool(false),
        page: Some("mouse"),
        hypr: hypr(
            "touchpad",
            "middle_button_emulation",
            Translate::Same,
            Default::Bool(false),
        ),
        options: &[("touchpad", "middle_button_emulation")],
    },
    Setting {
        id: "touchpad.enabled",
        kind: Kind::Bool,
        in_file: InFile::AsIs,
        default: Default::Bool(true),
        page: Some("touchpad"),
        hypr: None,
        options: &[],
    },
    Setting {
        id: "touchpad.disable_with_mouse",
        kind: Kind::Bool,
        in_file: InFile::AsIs,
        default: Default::Bool(false),
        page: Some("touchpad"),
        hypr: None,
        options: &[],
    },
    Setting {
        id: "touchpad.disable_with_external_touchpad",
        kind: Kind::Bool,
        in_file: InFile::AsIs,
        default: Default::Bool(false),
        page: Some("touchpad"),
        hypr: None,
        options: &[],
    },
    Setting {
        id: "touchpad.speed",
        kind: Kind::Number {
            min: -1.0,
            max: 1.0,
        },
        in_file: InFile::AsIs,
        default: Default::Number(0.0),
        page: Some("touchpad"),
        hypr: None,
        options: &[],
    },
    Setting {
        id: "touchpad.acceleration",
        kind: Kind::Acceleration(Device::Touchpad),
        in_file: InFile::AsIs,
        default: Default::Text("standard"),
        page: Some("touchpad"),
        hypr: None,
        options: &[],
    },
    Setting {
        id: "touchpad.resolution",
        kind: Kind::Resolutions,
        in_file: InFile::AsIs,
        default: Default::Absent,
        page: Some("touchpad"),
        hypr: None,
        options: &[],
    },
    Setting {
        id: "touchpad.left_handed",
        kind: Kind::Choice(&FOLLOWS_MOUSE),
        in_file: InFile::FollowsMouse,
        default: Default::Text("mouse"),
        page: Some("touchpad"),
        hypr: None,
        options: &[],
    },
    Setting {
        id: "touchpad.tap_to_click",
        kind: Kind::Bool,
        in_file: InFile::AsIs,
        default: Default::Bool(true),
        page: Some("touchpad"),
        hypr: hypr(
            "touchpad",
            "tap_to_click",
            Translate::Same,
            Default::Bool(true),
        ),
        options: &[("touchpad", "tap_to_click")],
    },
    Setting {
        id: "touchpad.tap_and_drag",
        kind: Kind::Bool,
        in_file: InFile::AsIs,
        default: Default::Bool(true),
        page: Some("touchpad"),
        hypr: hypr(
            "touchpad",
            "tap_and_drag",
            Translate::Same,
            Default::Bool(true),
        ),
        options: &[("touchpad", "tap_and_drag")],
    },
    Setting {
        id: "touchpad.disable_while_typing",
        kind: Kind::Bool,
        in_file: InFile::AsIs,
        default: Default::Bool(true),
        page: Some("touchpad"),
        hypr: hypr(
            "touchpad",
            "disable_while_typing",
            Translate::Same,
            Default::Bool(true),
        ),
        options: &[("touchpad", "disable_while_typing")],
    },
    Setting {
        id: "touchpad.natural_scroll",
        kind: Kind::Bool,
        in_file: InFile::AsIs,
        default: Default::Bool(true),
        page: Some("touchpad"),
        hypr: hypr(
            "touchpad",
            "natural_scroll",
            Translate::Same,
            Default::Bool(false),
        ),
        options: &[("touchpad", "natural_scroll")],
    },
    Setting {
        id: "touchpad.drag_lock",
        kind: Kind::Integer { min: 0, max: 2 },
        in_file: InFile::AsIs,
        default: Default::Number(0.0),
        page: Some("touchpad"),
        hypr: hypr(
            "touchpad",
            "drag_lock",
            Translate::Same,
            Default::Number(0.0),
        ),
        options: &[("touchpad", "drag_lock")],
    },
    Setting {
        id: "touchpad.secondary_click",
        kind: Kind::Choice(&SECONDARY_CLICK),
        in_file: InFile::AsIs,
        default: Default::Text("two_fingers"),
        page: Some("touchpad"),
        hypr: hypr(
            "touchpad",
            "clickfinger_behavior",
            Translate::SecondaryClick,
            Default::Text("corner"),
        ),
        options: &[("touchpad", "clickfinger_behavior")],
    },
    Setting {
        id: "touchpad.tap_button_map",
        kind: Kind::Choice(&TAP_BUTTON_MAP),
        in_file: InFile::AsIs,
        default: Default::Text("secondary"),
        page: Some("touchpad"),
        hypr: hypr(
            "touchpad",
            "tap_button_map",
            Translate::TapButtonMap,
            Default::Text("secondary"),
        ),
        options: &[("touchpad", "tap_button_map")],
    },
    Setting {
        id: "touchpad.scroll_speed",
        kind: Kind::Number { min: 0.1, max: 2.0 },
        in_file: InFile::AsIs,
        default: Default::Number(0.7),
        page: Some("touchpad"),
        hypr: hypr(
            "touchpad",
            "scroll_factor",
            Translate::Same,
            Default::Number(1.0),
        ),
        options: &[("touchpad", "scroll_factor")],
    },
    Setting {
        id: "touchpad.scroll_method",
        kind: Kind::Choice(&SCROLL_METHOD),
        in_file: InFile::AsIs,
        default: Default::Text("two_fingers"),
        page: Some("touchpad"),
        hypr: None,
        options: &[],
    },
    Setting {
        id: "touchpad.drag_3fg",
        kind: Kind::Integer { min: 0, max: 2 },
        in_file: InFile::AsIs,
        default: Default::Number(0.0),
        page: None,
        hypr: hypr(
            "touchpad",
            "drag_3fg",
            Translate::Same,
            Default::Number(0.0),
        ),
        options: &[("touchpad", "drag_3fg")],
    },
];

/// The setting stored under `input.<id>`.
pub fn setting(id: &str) -> Option<&'static Setting> {
    SETTINGS.iter().find(|setting| setting.id == id)
}

/// The setting a store key under `input.` sets, with what is left of the
/// key below it (`acceleration.profile` → `mouse.acceleration` and
/// `profile`).
pub fn setting_of_key(key: &str) -> Option<(&'static Setting, &str)> {
    let rest = key.strip_prefix(STORE_PREFIX)?.strip_prefix('.')?;
    SETTINGS.iter().find_map(|setting| {
        if rest == setting.id {
            return Some((setting, ""));
        }
        rest.strip_prefix(setting.id)
            .and_then(|below| below.strip_prefix('.'))
            .map(|below| (setting, below))
    })
}

/// The store key of `setting` (`input.mouse.speed`).
#[cfg(test)]
pub fn store_key(setting: &Setting) -> String {
    format!("{STORE_PREFIX}.{}", setting.id)
}

/// An acceleration as held: the choice, and the editor's handles when the
/// store has valid ones.
#[derive(Debug, Clone, PartialEq)]
pub struct Acceleration {
    pub profile: Profile,
    pub handles: Option<[f64; HANDLES]>,
}

impl Acceleration {
    /// The handles a curve is computed from: the stored ones, else those
    /// the editor starts from for this choice.
    pub fn handles_for(&self, device: Device) -> [f64; HANDLES] {
        self.handles
            .unwrap_or_else(|| curve::starting_handles(device, self.profile))
    }
}

/// A value a setting holds, checked against its kind.
#[derive(Debug, Clone, PartialEq)]
pub enum Held {
    Bool(bool),
    Number(f64),
    Integer(i64),
    Text(String),
    Acceleration(Acceleration),
    /// Touchpad names to units per mm, sorted by name.
    Resolutions(Vec<(String, f64)>),
}

/// `value` rounded at a thousandth, `-0` as `0`.
fn plain_number(value: f64) -> f64 {
    let value = (value * 1000.0).round() / 1000.0;
    if value == 0.0 {
        0.0
    } else {
        value
    }
}

/// Whether `name` is a screen's name the file may carry: 1 to 64
/// characters, none a control character.
pub fn is_name(name: &str) -> bool {
    let count = name.chars().count();
    (1..=64).contains(&count) && !name.chars().any(char::is_control)
}

/// Whether `name` is a device's name the file and the session may carry
/// (a measured touchpad's): 1 to 255 characters, none a control
/// character, as the base takes a measurement's key.
pub fn is_device_name(name: &str) -> bool {
    let count = name.chars().count();
    (1..=255).contains(&count) && !name.chars().any(char::is_control)
}

impl Setting {
    /// `value` (the store's, at this setting's key) as this setting holds
    /// it, or `None` when it isn't one it takes: another type, a number out
    /// of bounds or not finite, a word that isn't a choice. An acceleration
    /// without a valid profile is Standard; its handles are kept only when
    /// valid.
    pub fn accept(&self, value: &Value) -> Option<Held> {
        match (self.kind, value) {
            (Kind::Bool, Value::Bool(on)) => Some(Held::Bool(*on)),
            (Kind::Number { min, max }, Value::Number(number)) => {
                let value = number.as_f64().filter(|v| v.is_finite())?;
                let value = plain_number(value);
                (min..=max).contains(&value).then_some(Held::Number(value))
            }
            (Kind::Integer { min, max }, Value::Number(number)) => {
                let value = number
                    .as_f64()
                    .filter(|v| v.is_finite() && v.fract() == 0.0)?;
                let value = value as i64;
                (min..=max).contains(&value).then_some(Held::Integer(value))
            }
            (Kind::Choice(words), Value::String(word)) => words
                .iter()
                .find(|known| **known == word)
                .map(|known| Held::Text(known.to_string())),
            (Kind::Name, Value::String(name)) => is_name(name).then(|| Held::Text(name.clone())),
            (Kind::Acceleration(_), Value::Object(fields)) => {
                let profile = fields
                    .get("profile")
                    .and_then(Value::as_str)
                    .and_then(Profile::from_word)
                    .unwrap_or(Profile::Standard);
                let handles = fields.get("curve").and_then(curve::handles_of);
                Some(Held::Acceleration(Acceleration { profile, handles }))
            }
            (Kind::Resolutions, Value::Object(pads)) => {
                let mut out: Vec<(String, f64)> = pads
                    .iter()
                    .filter(|(name, _)| is_device_name(name))
                    .filter_map(|(name, value)| {
                        let value = value.as_f64().filter(|v| v.is_finite())?;
                        let value = plain_number(value);
                        let (low, high) = curve::RESOLUTION_RANGE;
                        (low..=high).contains(&value).then(|| (name.clone(), value))
                    })
                    .collect();
                out.sort_by(|a, b| a.0.cmp(&b.0));
                Some(Held::Resolutions(out))
            }
            _ => None,
        }
    }

    /// Whether `held` is this setting's default: then it isn't written.
    pub fn is_default(&self, held: &Held) -> bool {
        match (self.default, held) {
            (Default::Bool(default), Held::Bool(on)) => default == *on,
            (Default::Number(default), Held::Number(value)) => default == *value,
            (Default::Number(default), Held::Integer(value)) => default == *value as f64,
            (Default::Text(default), Held::Text(word)) => default == word,
            (Default::Text(default), Held::Acceleration(acceleration)) => {
                default == acceleration.profile.word()
            }
            (_, Held::Resolutions(pads)) => pads.is_empty(),
            _ => false,
        }
    }

    /// The value its control writes for its default, as JSON (`null` for
    /// an absent default); for an acceleration, its `profile`'s.
    #[cfg(test)]
    pub fn default_json(&self) -> Value {
        match self.default {
            Default::Bool(on) => Value::Bool(on),
            Default::Number(number) => serde_json::json!(number),
            Default::Text(word) => Value::String(word.to_string()),
            Default::Absent => Value::Null,
        }
    }

    /// The dotted paths of the Hyprland options a person's config sets it
    /// with, as the base names them (`input.sensitivity`,
    /// `input.touchpad.tap_to_click`, `cursor.no_warps`).
    pub fn option_keys(&self) -> Vec<String> {
        self.options
            .iter()
            .map(|(table, field)| match *table {
                "input" | "cursor" => format!("{table}.{field}"),
                table => format!("input.{table}.{field}"),
            })
            .collect()
    }

    /// The device of an acceleration setting.
    pub fn device(&self) -> Option<Device> {
        match self.kind {
            Kind::Acceleration(device) => Some(device),
            _ => None,
        }
    }

    /// Its Hyprland option's dotted path (`input.sensitivity`,
    /// `input.touchpad.tap_to_click`, `cursor.no_warps`).
    #[cfg(test)]
    pub fn option_path(&self) -> Option<String> {
        self.hypr.map(|hypr| match hypr.option {
            ("input", field) => format!("input.{field}"),
            ("cursor", field) => format!("cursor.{field}"),
            (table, field) => format!("input.{table}.{field}"),
        })
    }

    /// The setting's value for its Hyprland option's `option` value, as
    /// its control would write it; `None` for one it can't stand for.
    #[cfg(test)]
    pub fn value_of_option(&self, option: &Value) -> Option<Value> {
        let hypr = self.hypr?;
        let value = match (hypr.translate, option) {
            (Translate::Same, value) => value.clone(),
            (Translate::FollowMouse, Value::Number(mode)) => match mode.as_f64() {
                Some(1.0) => Value::from("hover"),
                Some(2.0) => Value::from("click"),
                _ => return None,
            },
            (Translate::Inverted, Value::Bool(on)) => Value::Bool(!on),
            (Translate::AccelProfile, Value::String(profile)) => match profile.as_str() {
                "" | "adaptive" => Value::from("standard"),
                "flat" => Value::from("none"),
                _ => return None,
            },
            (Translate::ScrollPoints, Value::String(points)) if points.is_empty() => {
                serde_json::json!(0.0)
            }
            (Translate::SecondaryClick, Value::Bool(fingers)) => {
                Value::from(if *fingers { "two_fingers" } else { "corner" })
            }
            (Translate::TapButtonMap, Value::String(map)) => match map.as_str() {
                "" | "lrm" => Value::from("secondary"),
                "lmr" => Value::from("middle"),
                _ => return None,
            },
            (Translate::ScrollButton, Value::Number(button)) => {
                match button.as_f64().map(|button| button as i64) {
                    Some(0) => Value::from("none"),
                    Some(274) => Value::from("middle"),
                    Some(275) => Value::from("back"),
                    Some(276) => Value::from("forward"),
                    _ => return None,
                }
            }
            _ => return None,
        };
        let value = match self.kind {
            Kind::Acceleration(_) => serde_json::json!({ "profile": value }),
            _ => value,
        };
        self.accept(&value).map(|_| match self.kind {
            Kind::Acceleration(_) => value["profile"].clone(),
            _ => value,
        })
    }
}

/// Whether the write of `value` at `key`, a key of the `hyprland` store
/// (`input.mouse.speed`), set a setting of the pages back to its default:
/// the app then takes the key out of the store, as the reset arrow does, so
/// the setting follows the base's default, a later one too. An
/// acceleration set back to Standard takes out its choice only: the
/// editor's handles stay for a later Custom.
///
/// TRANSITIONAL until Settings drops its copy: Settings writes
/// the store and keeps its own copy; this twin is kept for the check that
/// goes red when the two diverge (the twins contract).
/// Nothing here calls it.
#[allow(dead_code)]
pub fn default_written(key: &str, value: &Value) -> bool {
    let Some((setting, below)) = setting_of_key(key) else {
        return false;
    };
    match (setting.kind, below) {
        (Kind::Acceleration(_), "profile") => value.as_str() == Some(Profile::Standard.word()),
        (Kind::Acceleration(_), _) | (Kind::Resolutions, _) => false,
        (_, "") => setting
            .accept(value)
            .is_some_and(|held| setting.is_default(&held)),
        _ => false,
    }
}
