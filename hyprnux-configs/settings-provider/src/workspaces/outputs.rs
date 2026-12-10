//! The connected screens as the workspace pins need them: what
//! `hyprctl monitors all -j` says of each (its connector name, its
//! description, its place, the screen it mirrors), and the one name a pin
//! gives a screen.
//!
//! Reduced from Settings' `src/hyprland/mod.rs` (`MonitorInfo`,
//! `detect_monitors`'s filtering, `is_virtual_monitor`,
//! `config_identifier`) and `src/hyprland/outputs.rs` (`selector`): the
//! same screens are kept and named alike, so the spread the utility
//! offers is the value Settings' screen menu offers.

use serde_json::Value;

/// One connected screen, as much as a pin needs of it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MonitorInfo {
    /// Its connector name (`DP-1`).
    pub name: String,
    /// Its description (`Dell Inc. DELL U2725QE 12MQC84`), empty when
    /// unknown.
    pub description: String,
    pub x: i32,
    pub y: i32,
    /// `"none"`, or the name of the screen it mirrors.
    pub mirror_of: String,
}

/// The screens `hyprctl monitors all -j` printed in `stdout`: every one
/// that is on (a mirror included, which `monitors -j` leaves out) and
/// real ([`is_virtual_monitor`]), `mirror_of` turned from Hyprland's id
/// into that screen's name. None when it isn't a JSON list.
pub fn parse_monitors(stdout: &str) -> Vec<MonitorInfo> {
    serde_json::from_str::<Vec<Value>>(stdout)
        .map(|json| monitors_from_json(&json))
        .unwrap_or_default()
}

fn monitors_from_json(monitors: &[Value]) -> Vec<MonitorInfo> {
    let name_of = |id: &str| {
        monitors
            .iter()
            .find(|m| {
                let n = m.get("id").and_then(Value::as_i64);
                n.is_some_and(|n| n.to_string() == id)
            })
            .and_then(|m| m.get("name")?.as_str())
            .map(str::to_string)
    };
    monitors
        .iter()
        .filter(|m| m.get("disabled").and_then(Value::as_bool) != Some(true))
        .filter_map(parse_monitor)
        .filter(|m| !is_virtual_monitor(&m.name))
        .map(|mut m| {
            if let Some(name) = name_of(&m.mirror_of) {
                m.mirror_of = name;
            }
            m
        })
        .collect()
}

/// One screen; `None` without a name or a size (Settings' rule).
fn parse_monitor(m: &Value) -> Option<MonitorInfo> {
    let name = m.get("name")?.as_str()?.to_string();
    m.get("width")?.as_u64()?;
    m.get("height")?.as_u64()?;
    Some(MonitorInfo {
        name,
        description: m
            .get("description")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_string(),
        x: m.get("x").and_then(Value::as_i64).unwrap_or(0) as i32,
        y: m.get("y").and_then(Value::as_i64).unwrap_or(0) as i32,
        mirror_of: m
            .get("mirrorOf")
            .and_then(Value::as_str)
            .unwrap_or("none")
            .to_string(),
    })
}

/// Whether `name` is a virtual output rather than a real screen: the
/// headless backend's `HEADLESS-<N>` and `FALLBACK`, a cast's
/// `HYPRNUX-CAST-…` (Settings' `is_virtual_monitor`).
pub fn is_virtual_monitor(name: &str) -> bool {
    name.starts_with("HEADLESS-") || name == "FALLBACK" || name.starts_with(CAST_SCREEN_PREFIX)
}

/// The extend screen's name prefix, from hyprnux-beam's contract
/// (`docs/contract.md` in that package, « The extend screen »).
const CAST_SCREEN_PREFIX: &str = "HYPRNUX-CAST-";

/// The name a pin gives `monitor`, one of `monitors` (the connected ones):
/// `desc:<description>`, or the connector name when the description is
/// empty or another real screen of `monitors` has the same one (Settings'
/// `outputs::selector`, the Displays page's `config_identifier`).
pub fn selector(monitor: &MonitorInfo, monitors: &[MonitorInfo]) -> String {
    let shared = monitors
        .iter()
        .filter(|other| !is_virtual_monitor(&other.name))
        .filter(|other| other.description == monitor.description)
        .count()
        > 1;
    if shared || monitor.description.is_empty() {
        monitor.name.clone()
    } else {
        format!("desc:{}", monitor.description)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// `hyprctl monitors all -j` as Hyprland prints it, trimmed: a laptop
    /// panel, a screen mirroring it, one turned off, a bench's headless
    /// output and an entry with no size.
    const MONITORS: &str = r#"[
        {"id": 0, "name": "eDP-1", "description": "Samsung Display Corp. 0x4202",
         "width": 3840, "height": 2400, "x": 0, "y": 0, "mirrorOf": "none"},
        {"id": 1, "name": "DP-6", "description": "Dell Inc. DELL U2725QE 12MQC84",
         "width": 3840, "height": 2160, "x": 2400, "y": 0, "mirrorOf": "0"},
        {"id": 2, "name": "DP-7", "description": "Off", "width": 1920, "height": 1080,
         "disabled": true},
        {"id": 3, "name": "HEADLESS-1", "description": "", "width": 1920, "height": 1080},
        {"id": 4, "name": "DP-8", "description": "No size"}
    ]"#;

    #[test]
    fn the_real_screens_that_are_on_are_kept_with_their_mirror_named() {
        let monitors = parse_monitors(MONITORS);
        let names: Vec<&str> = monitors.iter().map(|m| m.name.as_str()).collect();
        assert_eq!(names, ["eDP-1", "DP-6"]);
        assert_eq!(monitors[0].mirror_of, "none");
        assert_eq!(monitors[1].mirror_of, "eDP-1");
        assert_eq!((monitors[1].x, monitors[1].y), (2400, 0));
        for bad in ["", "ok", "{}", "[3]"] {
            assert!(parse_monitors(bad).is_empty(), "{bad}");
        }
    }

    #[test]
    fn only_virtual_names_are_virtual() {
        for name in ["HEADLESS-1", "FALLBACK", "HYPRNUX-CAST-a1"] {
            assert!(is_virtual_monitor(name), "{name}");
        }
        for name in ["HEADLESS", "eDP-1", "DP-1", "FALLBACK-1"] {
            assert!(!is_virtual_monitor(name), "{name}");
        }
    }
}
