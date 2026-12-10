//! The workspace pins' rules, pure: what a pin may be (the one check the
//! page and the `settings.lua` writer share), the screen a pin names for a
//! connected output, the automatic spread, and the effective rules
//! `hyprctl workspacerules -j` reports.
//!
//! A pin is a workspace id `"1"` to `"99"`, written as Hyprland names it
//! (never `"03"` nor `"+3"`), on a fixed screen: `desc:<description>`, or a
//! connector name. The Hyprnux base checks the same and reports a pin it
//! refuses (`hyprnux-configs/hyprland/lib/consumers.lua`, `pin_problem`);
//! the shared cases are `hyprnux-configs/docs/settings-vectors.json`, which
//! the tests below read.
//!
//! The pins' checks are the utility's alone, which writes `settings.lua`
//! too (`apps sync`). Settings keeps `MAX_ID`, `workspace_id` and
//! `stored_of`, item by item the same, for what its Workspaces page reads
//! (Settings' `src/hyprland_input/workspaces_source/rules.rs`): a
//! change to one copy is made to the other in the same commit.

use std::collections::BTreeMap;

use serde_json::Value;

use super::outputs::{is_virtual_monitor, MonitorInfo};

/// The highest workspace a pin may name.
pub const MAX_ID: u8 = 99;

/// The longest selector, in bytes (`desc:` included).
const MAX_SELECTOR_BYTES: usize = 200;

/// The longest connector name, in bytes.
const MAX_NAME_BYTES: usize = 64;

/// Why a pin's screen is refused.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PinProblem {
    /// Not a string, or longer than 200 bytes.
    Shape,
    /// `desc:` with nothing but spaces after it, a control character or a
    /// comma (Hyprland drops commas from descriptions).
    Description,
    /// Neither `desc:…` nor a connector name (`[A-Za-z0-9._-]`, at most 64
    /// bytes).
    Name,
    /// A virtual output: the bench's `HEADLESS-*`, `FALLBACK`, a cast
    /// screen.
    Virtual,
    /// A selector Hyprland reads relative to the moment: `current`, a
    /// direction letter, an output id, `-N`.
    Relative,
}

impl PinProblem {
    /// The code `pin.<n>.problem` shows.
    pub fn code(self) -> &'static str {
        match self {
            Self::Shape => "shape",
            Self::Description => "description",
            Self::Name => "name",
            Self::Virtual => "virtual",
            Self::Relative => "relative",
        }
    }
}

/// The workspace a pin's key names: `"1"` to `"99"` exactly, no sign, no
/// leading zero.
pub fn workspace_id(key: &str) -> Option<u8> {
    let bytes = key.as_bytes();
    let plain = match bytes {
        [first] => (b'1'..=b'9').contains(first),
        [first, second] => (b'1'..=b'9').contains(first) && second.is_ascii_digit(),
        _ => false,
    };
    plain.then(|| key.parse().ok()).flatten()
}

/// Why `value` can't be a pin's screen, `None` when it can.
pub fn pin_problem(value: &Value) -> Option<PinProblem> {
    match value {
        Value::String(selector) => selector_problem(selector),
        _ => Some(PinProblem::Shape),
    }
}

/// [`pin_problem`] of a string, in the base's order: the length, then a
/// `desc:` selector's description, then a connector name's form, a virtual
/// output, a relative selector.
pub fn selector_problem(selector: &str) -> Option<PinProblem> {
    if selector.len() > MAX_SELECTOR_BYTES {
        return Some(PinProblem::Shape);
    }
    if let Some(description) = selector.strip_prefix("desc:") {
        // Lua's `%s` and `%c`, byte by byte.
        let blank = description
            .bytes()
            .all(|b| matches!(b, b' ' | b'\t' | b'\n' | 0x0B | 0x0C | b'\r'));
        let control = description.bytes().any(|b| b < 0x20 || b == 0x7F);
        return (blank || control || description.contains(',')).then_some(PinProblem::Description);
    }
    let name = !selector.is_empty()
        && selector.len() <= MAX_NAME_BYTES
        && selector
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'_' | b'-'));
    if !name {
        return Some(PinProblem::Name);
    }
    if is_virtual_monitor(selector) {
        return Some(PinProblem::Virtual);
    }
    let digits = selector.strip_prefix('-').unwrap_or(selector);
    let number = !digits.is_empty() && digits.bytes().all(|b| b.is_ascii_digit());
    let relative = selector == "current" || matches!(selector, "l" | "r" | "u" | "d") || number;
    relative.then_some(PinProblem::Relative)
}

/// The pins a store's `workspacePins` object holds that may be written:
/// a valid id on a valid screen. `""` is "no fixed screen" (what the
/// page's « No fixed screen » writes), anything else refused is left out.
pub fn pins_of(pins: &Value) -> BTreeMap<u8, String> {
    let Some(pins) = pins.as_object() else {
        return BTreeMap::new();
    };
    pins.iter()
        .filter_map(|(key, value)| {
            let id = workspace_id(key)?;
            let selector = value.as_str().filter(|s| !s.is_empty())?;
            selector_problem(selector)
                .is_none()
                .then(|| (id, selector.to_string()))
        })
        .collect()
}

/// Every entry of a store's `workspacePins` object whose key is a
/// workspace id, as stored (what the page shows, refused ones included).
pub fn stored_of(pins: &Value) -> BTreeMap<u8, Value> {
    let Some(pins) = pins.as_object() else {
        return BTreeMap::new();
    };
    pins.iter()
        .filter_map(|(key, value)| Some((workspace_id(key)?, value.clone())))
        .collect()
}

/// The screen a pin names for `monitor`, one of `outputs` (the connected
/// ones): exactly the value Settings' `outputs` source's `selectors` offer
/// for it ([`super::outputs::selector`]), so the automatic spread and a
/// screen picked in the menu are always the same string; `None` when that
/// value may not be pinned (a virtual output, a description the base
/// refuses).
pub fn output_selector(monitor: &MonitorInfo, outputs: &[MonitorInfo]) -> Option<String> {
    let selector = super::outputs::selector(monitor, outputs);
    selector_problem(&selector).is_none().then_some(selector)
}

/// The automatic spread of workspaces `1..=count` over `outputs`: the real
/// ones that mirror nothing and can be pinned, left to right (by `x`, then
/// `y`), each a block of consecutive workspaces, the first ones one larger
/// when the count doesn't divide (10 over 3: 4, 3, 3), each named as
/// [`output_selector`] names it. `None` with fewer than two such outputs
/// (nothing to spread), or (never with distinct connector names) when two
/// of them would be named alike.
pub fn spread(outputs: &[MonitorInfo], count: u8) -> Option<BTreeMap<u8, String>> {
    let mut eligible: Vec<(&MonitorInfo, String)> = outputs
        .iter()
        .filter(|m| m.mirror_of == "none" && !is_virtual_monitor(&m.name))
        .filter_map(|m| Some((m, output_selector(m, outputs)?)))
        .collect();
    if eligible.len() < 2 {
        return None;
    }
    eligible.sort_by_key(|(m, _)| (m.x, m.y));
    let mut selectors: Vec<&str> = eligible.iter().map(|(_, s)| s.as_str()).collect();
    selectors.sort_unstable();
    selectors.dedup();
    if selectors.len() != eligible.len() {
        return None;
    }
    let count = usize::from(count.clamp(1, MAX_ID));
    let k = eligible.len();
    let mut out = BTreeMap::new();
    let mut id = 1usize;
    for (i, (_, selector)) in eligible.iter().enumerate() {
        let size = count / k + usize::from(i < count % k);
        for _ in 0..size {
            out.insert(id as u8, selector.clone());
            id += 1;
        }
    }
    Some(out)
}

/// The screen each workspace's effective rule names, from `hyprctl
/// workspacerules -j`: only plain workspace ids (`"3"`) with a non-empty
/// `monitor`. Strict: anything else than a list of objects each with a
/// string `workspaceString` (and a string `monitor` when there is one) is
/// refused whole (`None`: not known).
pub fn rule_monitors(json: &str) -> Option<BTreeMap<u8, String>> {
    let rules: Vec<Value> = serde_json::from_str(json).ok()?;
    let mut out = BTreeMap::new();
    for rule in &rules {
        let rule = rule.as_object()?;
        let workspace = rule.get("workspaceString")?.as_str()?;
        let monitor = match rule.get("monitor") {
            None => None,
            Some(monitor) => Some(monitor.as_str()?),
        };
        if let (Some(id), Some(monitor)) = (workspace_id(workspace), monitor) {
            if !monitor.is_empty() {
                out.insert(id, monitor.to_string());
            }
        }
    }
    Some(out)
}

/// How a screen selector reads for a person: the description of a
/// `desc:` selector, a connector name as it is.
pub fn screen_label(selector: &str) -> &str {
    selector.strip_prefix("desc:").unwrap_or(selector)
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use serde_json::json;
    use std::path::Path;

    pub(crate) fn monitor(name: &str, description: &str, x: i32, y: i32) -> MonitorInfo {
        MonitorInfo {
            name: name.into(),
            description: description.into(),
            x,
            y,
            mirror_of: "none".into(),
        }
    }

    #[test]
    fn a_workspace_id_is_1_to_99_written_plainly() {
        for (key, id) in [
            ("1", Some(1)),
            ("9", Some(9)),
            ("10", Some(10)),
            ("99", Some(99)),
        ] {
            assert_eq!(workspace_id(key), id, "{key}");
        }
        for key in [
            "0", "100", "03", "+3", "-3", " 3", "3 ", "web", "", "1e1", "٣",
        ] {
            assert_eq!(workspace_id(key), None, "{key:?}");
        }
    }

    #[test]
    fn the_validation_table() {
        let long_desc = format!("desc:{}", "x".repeat(195));
        let too_long = format!("desc:{}", "x".repeat(196));
        let accepted = [
            "desc:Samsung Display Corp. 0x4202",
            "desc:Dell Inc. DELL U2725QE 12MQC84",
            "desc:Écran Société 27\"",
            long_desc.as_str(),
            "DP-1",
            "eDP-1",
            "HDMI-A-1",
            "Virtual_1.2",
            "HEADLESS",
            "currently",
            "lr",
            "1a",
        ];
        for selector in accepted {
            assert_eq!(selector_problem(selector), None, "{selector:?}");
        }
        let refused = [
            (too_long.as_str(), PinProblem::Shape),
            ("desc:", PinProblem::Description),
            ("desc:   ", PinProblem::Description),
            ("desc:Dell, Inc.", PinProblem::Description),
            ("desc:Dell\nInc.", PinProblem::Description),
            ("desc:Dell\tInc.", PinProblem::Description),
            ("desc:Dell\u{7f}", PinProblem::Description),
            ("", PinProblem::Name),
            ("DP 1", PinProblem::Name),
            ("DP-1]", PinProblem::Name),
            ("+1", PinProblem::Name),
            ("desk:DP-1", PinProblem::Name),
            ("HEADLESS-1", PinProblem::Virtual),
            ("FALLBACK", PinProblem::Virtual),
            ("HYPRNUX-CAST-1", PinProblem::Virtual),
            ("current", PinProblem::Relative),
            ("l", PinProblem::Relative),
            ("r", PinProblem::Relative),
            ("u", PinProblem::Relative),
            ("d", PinProblem::Relative),
            ("2", PinProblem::Relative),
            ("-1", PinProblem::Relative),
        ];
        for (selector, problem) in refused {
            assert_eq!(selector_problem(selector), Some(problem), "{selector:?}");
        }
        assert_eq!(selector_problem(&"D".repeat(65)), Some(PinProblem::Name));
        assert_eq!(selector_problem(&"D".repeat(64)), None);
        assert_eq!(pin_problem(&json!(3)), Some(PinProblem::Shape));
        assert_eq!(pin_problem(&json!(null)), Some(PinProblem::Shape));
    }

    #[test]
    fn only_valid_pins_are_kept_and_an_empty_one_is_no_pin() {
        let stored = json!({
            "1": "desc:Samsung Display Corp. 0x4202",
            "2": "",
            "3": "HEADLESS-1",
            "03": "DP-1",
            "4": 4,
            "10": "DP-1"
        });
        assert_eq!(
            pins_of(&stored),
            BTreeMap::from([
                (1, "desc:Samsung Display Corp. 0x4202".to_string()),
                (10, "DP-1".to_string()),
            ])
        );
        assert_eq!(
            stored_of(&stored).keys().copied().collect::<Vec<_>>(),
            vec![1, 2, 3, 4, 10]
        );
        assert!(pins_of(&json!("DP-1")).is_empty());
    }

    /// The base's own cases (`hyprnux-configs/docs/settings-vectors.json`):
    /// a file is accepted exactly when the base reports nothing, a refused
    /// pin is one report, and what the writer keeps ([`pins_of`]) is what
    /// the base turns into rules, in the same order (the first pin of each
    /// screen its default). Never the base's English texts.
    #[test]
    fn the_base_s_vectors_agree() {
        let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("../docs/settings-vectors.json");
        let text = std::fs::read_to_string(&path).expect("hyprnux-configs is in the checkout");
        let vectors: Value = serde_json::from_str(&text).unwrap();
        let vectors = vectors["vectors"].as_array().expect("a vectors list");
        assert!(!vectors.is_empty());
        let mut seen = 0;
        for vector in vectors {
            let name = vector["name"].as_str().unwrap();
            let Some(pins) = vector["file"].get("workspace_pins") else {
                continue;
            };
            seen += 1;
            let problems = vector["problems"].as_array().unwrap();
            let refused = match pins.as_object() {
                None => 1,
                Some(pins) => pins
                    .iter()
                    .filter(|(key, value)| {
                        workspace_id(key).is_none() || pin_problem(value).is_some()
                    })
                    .count(),
            };
            assert_eq!(refused, problems.len(), "{name}");
            assert_eq!(refused == 0, problems.is_empty(), "{name}");

            // What the writer keeps, in its order, is the base's rules.
            let kept = pins_of(pins);
            let mut first = std::collections::BTreeSet::new();
            let ours: Vec<Value> = kept
                .iter()
                .map(|(id, selector)| {
                    let mut rule = json!({ "workspace": id.to_string(), "monitor": selector });
                    if first.insert(selector.clone()) {
                        rule["default"] = json!(true);
                    }
                    rule
                })
                .collect();
            assert_eq!(&Value::Array(ours), &vector["rules"], "{name}");
        }
        assert!(seen > 0, "no workspace_pins case");
    }

    #[test]
    fn an_output_s_screen_follows_the_displays_page_rule() {
        let alone = |m: &MonitorInfo| output_selector(m, std::slice::from_ref(m));
        let internal = monitor("eDP-1", "Samsung Display Corp. 0x4202", 0, 0);
        assert_eq!(
            alone(&internal).as_deref(),
            Some("desc:Samsung Display Corp. 0x4202")
        );
        assert_eq!(alone(&monitor("DP-6", "", 0, 0)).as_deref(), Some("DP-6"));
        assert_eq!(
            alone(&monitor("DP-6", "Odd, Inc. 27", 0, 0)),
            None,
            "a description the base refuses: the menu offers no pin for it either"
        );
        assert_eq!(alone(&monitor("HEADLESS-1", "", 0, 0)), None);
        // Twins without a serial number: each by its connector.
        let twins = [
            monitor("DP-1", "Dell Inc. DELL U2725QE", 0, 0),
            monitor("DP-2", "Dell Inc. DELL U2725QE", 1920, 0),
            monitor("HEADLESS-1", "Dell Inc. DELL U2725QE", 4000, 0),
        ];
        assert_eq!(output_selector(&twins[0], &twins).as_deref(), Some("DP-1"));
        assert_eq!(output_selector(&twins[1], &twins).as_deref(), Some("DP-2"));
        assert_eq!(
            output_selector(&twins[0], &twins[..1]).as_deref(),
            Some("desc:Dell Inc. DELL U2725QE")
        );
    }

    fn sizes(spread: &BTreeMap<u8, String>, screens: &[&str]) -> Vec<usize> {
        screens
            .iter()
            .map(|screen| spread.values().filter(|s| s.as_str() == *screen).count())
            .collect()
    }

    #[test]
    fn the_spread_gives_contiguous_blocks_left_to_right() {
        let outputs = vec![
            monitor("DP-2", "Right", 3840, 0),
            monitor("eDP-1", "Left", -1920, 200),
            monitor("DP-1", "Middle", 1920, 0),
            monitor("HEADLESS-1", "", 9000, 0),
        ];
        let spread10 = spread(&outputs, 10).expect("three screens");
        assert_eq!(
            sizes(&spread10, &["desc:Left", "desc:Middle", "desc:Right"]),
            vec![4, 3, 3]
        );
        assert_eq!(
            spread10.keys().copied().collect::<Vec<_>>(),
            (1..=10).collect::<Vec<u8>>()
        );
        assert_eq!(spread10[&1], "desc:Left");
        assert_eq!(spread10[&4], "desc:Left");
        assert_eq!(spread10[&5], "desc:Middle");
        assert_eq!(spread10[&8], "desc:Right");
        assert_eq!(spread10[&10], "desc:Right");

        let two = &outputs[..2];
        assert_eq!(
            sizes(&spread(two, 10).unwrap(), &["desc:Left", "desc:Right"]),
            vec![5, 5]
        );
        assert_eq!(
            sizes(
                &spread(&outputs, 2).unwrap(),
                &["desc:Left", "desc:Middle", "desc:Right"]
            ),
            vec![1, 1, 0]
        );
    }

    #[test]
    fn no_spread_over_one_screen_or_a_mirror_and_twins_by_connector() {
        let left = monitor("eDP-1", "Left", 0, 0);
        assert_eq!(spread(std::slice::from_ref(&left), 10), None);
        let mut mirror = monitor("DP-1", "Mirror", 1920, 0);
        mirror.mirror_of = "eDP-1".into();
        assert_eq!(spread(&[left.clone(), mirror], 10), None);
        let twins = [
            monitor("DP-1", "Dell Inc. DELL U2725QE", 0, 0),
            monitor("DP-2", "Dell Inc. DELL U2725QE", 1920, 0),
        ];
        let spread = spread(&twins, 10).expect("told apart by connector");
        assert_eq!(sizes(&spread, &["DP-1", "DP-2"]), vec![5, 5]);
    }

    /// `hyprctl workspacerules -j` as Hyprland 0.56 prints it.
    pub(crate) const RULES_FIXTURE: &str = r#"[{
    "workspaceString": "special:special",
    "enabled": true,
    "gapsOut": [30, 30, 30, 30]
},{
    "workspaceString": "1",
    "enabled": true,
    "monitor": "eDP-1",
    "onCreatedEmpty": "[fullscreen] slack"
},{
    "workspaceString": "6",
    "enabled": true,
    "monitor": "desc:Dell Inc. DELL U2725QE 12MQC84",
    "default": true
},{
    "workspaceString": "r[7-9]",
    "enabled": true,
    "monitor": "DP-6"
},{
    "workspaceString": "special:top",
    "enabled": true,
    "monitor": "DP-6"
},{
    "workspaceString": "4",
    "enabled": true,
    "gapsIn": [2, 2, 2, 2]
}]"#;

    #[test]
    fn the_effective_rules_name_plain_workspaces_only() {
        assert_eq!(
            rule_monitors(RULES_FIXTURE),
            Some(BTreeMap::from([
                (1, "eDP-1".to_string()),
                (6, "desc:Dell Inc. DELL U2725QE 12MQC84".to_string()),
            ]))
        );
        assert_eq!(rule_monitors("[]"), Some(BTreeMap::new()));
        for bad in [
            "",
            "{}",
            "ok",
            r#"[{"monitor": "DP-1"}]"#,
            r#"[{"workspaceString": 1}]"#,
            r#"[{"workspaceString": "1", "monitor": 2}]"#,
            r#"[3]"#,
        ] {
            assert_eq!(rule_monitors(bad), None, "{bad}");
        }
        assert_eq!(screen_label("desc:Dell Inc. X"), "Dell Inc. X");
        assert_eq!(screen_label("eDP-1"), "eDP-1");
    }
}
