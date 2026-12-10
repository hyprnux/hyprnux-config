//! Two lists this utility took over from Settings with the keybinds engine:
//! the app roles a catalog `app` action may name, and the US key
//! names of the keys that move with the keyboard layout.

/// The app roles, in the base's own order (`M.ROLES` in
/// `hyprnux-configs/hyprland/lib/apps.lua`; a test compares the two).
pub const APP_ROLES: [&str; 13] = [
    "terminal",
    "fileManager",
    "browser",
    "codeEditor",
    "officeSoftware",
    "textEditor",
    "volumeMixer",
    "taskManager",
    "imageViewer",
    "mediaPlayer",
    "audioPlayer",
    "documentViewer",
    "archiveManager",
];

/// The US key names of the layout-dependent keys, by code: what a bind
/// written by name in the US layout uses. `check-shortcuts` flags these in
/// a catalog (`layout-dependent-name`). The ISO key (94) has no entry: US
/// keyboards lack it.
pub const US_NAMES: [(u32, &str); 21] = [
    (10, "1"),
    (11, "2"),
    (12, "3"),
    (13, "4"),
    (14, "5"),
    (15, "6"),
    (16, "7"),
    (17, "8"),
    (18, "9"),
    (19, "0"),
    (20, "minus"),
    (21, "equal"),
    (34, "bracketleft"),
    (35, "bracketright"),
    (47, "semicolon"),
    (48, "apostrophe"),
    (49, "grave"),
    (51, "backslash"),
    (59, "comma"),
    (60, "period"),
    (61, "slash"),
];

/// The other names xkb gives two of these keysyms. Settings compares key
/// names through libxkbcommon; this utility links no library, so the two
/// aliases a catalog may meet are spelled out.
const ALIASES: [(&str, &str); 2] = [("quoteright", "apostrophe"), ("quoteleft", "grave")];

/// The code a US key name stands for (`minus` is 20, and so is `MINUS`;
/// `quoteright` is 48), compared case-insensitively.
pub fn us_name_code(key: &str) -> Option<u32> {
    let key = ALIASES
        .iter()
        .find(|(alias, _)| alias.eq_ignore_ascii_case(key))
        .map_or(key, |&(_, name)| name);
    US_NAMES
        .iter()
        .find(|(_, name)| name.eq_ignore_ascii_case(key))
        .map(|&(code, _)| code)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn us_names_by_code() {
        assert_eq!(us_name_code("Minus"), Some(20));
        assert_eq!(us_name_code("PERIOD"), Some(60));
        assert_eq!(us_name_code("KP_1"), None);
        assert_eq!(us_name_code("quoteright"), Some(48));
        assert_eq!(us_name_code("quoteleft"), Some(49));
    }

    /// The roles of the base's `apps.lua`, in its order.
    #[test]
    fn the_roles_are_the_base_s() {
        let lua = std::fs::read_to_string(
            std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../hyprland/lib/apps.lua"),
        )
        .expect("the base's apps.lua");
        let start = lua.find("M.ROLES = {").expect("M.ROLES in apps.lua");
        let block = &lua[start..];
        let end = block.find('}').expect("the end of M.ROLES");
        let roles: Vec<&str> = block[..end].split('"').skip(1).step_by(2).collect();
        assert_eq!(roles, APP_ROLES);
    }
}
