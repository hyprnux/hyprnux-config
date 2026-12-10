//! Hyprland bind combos: `(modmask, key)`, matched the same way Hyprland's
//! own `removeKeybind` does — case-insensitive on the key, but depending on
//! the modifier *order* for the text Settings writes (see
//! [`Combo::unbind_texts`]). This is a Rust port of the pieces of
//! Hyprland's `parseKeyString`/modifier grammar the reconciliation
//! rests on — distinct from `hyprnux_ui::shortcut::Shortcut`, which only
//! ever displays/captures `SUPER`/`CTRL`/`ALT`/`SHIFT` for the `keybind` control
//! and never computes a modmask: this module is the reconciliation/generation side, matching
//! *any* live bind Hyprland reports, including the four modifiers the
//! `keybind` control never offers (`CAPS`/`MOD2`/`MOD3`/`MOD5`).
//!
//! The part of `hyprnux-settings`' `combo` this utility's engine
//! uses. What only the page needs (which keys need a modifier held, the
//! modifier-tap keycaps) stays in Settings.

/// One of Hyprland's eight bind modifiers (`wlr_keyboard` modifier bits).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Modifier {
    Super,
    Ctrl,
    Alt,
    Shift,
    Caps,
    Mod2,
    Mod3,
    Mod5,
}

/// Canonical order, the one every combo of several modifiers is written
/// in: `SUPER, CTRL, ALT, SHIFT`, then `CAPS, MOD2, MOD3, MOD5`
/// when those bits are also set.
pub const CANONICAL_ORDER: [Modifier; 8] = [
    Modifier::Super,
    Modifier::Ctrl,
    Modifier::Alt,
    Modifier::Shift,
    Modifier::Caps,
    Modifier::Mod2,
    Modifier::Mod3,
    Modifier::Mod5,
];

impl Modifier {
    /// The bit `hyprctl binds -j`'s `modmask` sets for this modifier.
    /// For example, `"SUPER + SHIFT + L"` reports `modmask: 65` =
    /// `64 (SUPER) | 1 (SHIFT)`.
    pub const fn bit(self) -> u32 {
        match self {
            Self::Shift => 1,
            Self::Caps => 2,
            Self::Ctrl => 4,
            Self::Alt => 8,
            Self::Mod2 => 16,
            Self::Mod3 => 32,
            Self::Super => 64,
            Self::Mod5 => 128,
        }
    }

    /// The exact-uppercase spelling Settings always *writes* (never an
    /// alias) — Hyprland's own Lua modifier tokens.
    pub fn canonical_name(self) -> &'static str {
        match self {
            Self::Super => "SUPER",
            Self::Ctrl => "CTRL",
            Self::Alt => "ALT",
            Self::Shift => "SHIFT",
            Self::Caps => "CAPS",
            Self::Mod2 => "MOD2",
            Self::Mod3 => "MOD3",
            Self::Mod5 => "MOD5",
        }
    }

    /// Every alias [`Combo::parse`] accepts for this modifier,
    /// case-insensitively. Includes
    /// [`canonical_name`](Self::canonical_name) itself. `pub(crate)`: only
    /// [`classify_modifier`] (this module) reads it — `renderer::query`'s
    /// own alias table is a separate, narrower list, not built from this
    /// one.
    pub(crate) fn aliases(self) -> &'static [&'static str] {
        match self {
            Self::Super => &["SUPER", "WIN", "LOGO", "MOD4", "META"],
            Self::Ctrl => &["CTRL", "CONTROL"],
            Self::Alt => &["ALT", "MOD1"],
            Self::Shift => &["SHIFT"],
            Self::Caps => &["CAPS"],
            Self::Mod2 => &["MOD2"],
            Self::Mod3 => &["MOD3"],
            Self::Mod5 => &["MOD5"],
        }
    }
}

/// Recognizes a bare modifier token, alias- and case-insensitive. A
/// modifier-tap's side spelling (`Super_L`) is *not* recognized here — it
/// has no bare-modifier alias, so it's classified as the key instead, same
/// as `hyprnux_ui::shortcut`'s own `classify_modifier`.
fn classify_modifier(token: &str) -> Option<Modifier> {
    CANONICAL_ORDER.into_iter().find(|m| {
        m.aliases()
            .iter()
            .any(|alias| alias.eq_ignore_ascii_case(token))
    })
}

/// Why [`Combo::parse`] rejected some `keys` text.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ParseError {
    /// No key at all (only modifiers, or empty text).
    MissingKey,
    /// Two non-modifier tokens (only one key is allowed).
    TwoKeys,
    /// A modifier token came after the key.
    ModifierAfterKey,
    /// The key token itself contains a space.
    KeyHasSpace,
}

/// One Hyprland bind combo: a modifier bitmask plus its key token, case
/// preserved as given — equality is Hyprland's own `removeKeybind`
/// normalization (modmask, then the key lowercased).
#[derive(Debug, Clone)]
pub struct Combo {
    pub modmask: u32,
    pub key: String,
}

impl PartialEq for Combo {
    fn eq(&self, other: &Self) -> bool {
        self.modmask == other.modmask && self.key.eq_ignore_ascii_case(&other.key)
    }
}
impl Eq for Combo {}

impl Combo {
    pub fn new(modmask: u32, key: impl Into<String>) -> Self {
        Self {
            modmask,
            key: key.into(),
        }
    }

    /// A Rust port of Hyprland's own `parseKeyString`:
    /// modifiers first (any alias, case-insensitive), then exactly one key
    /// token. `mouse:N`, `mouse_up`/`mouse_down`/`mouse_left`/`mouse_right`,
    /// `switch:…` and `code:N` are ordinary key tokens — nothing beyond
    /// this shape is validated; an unknown keysym is left for Hyprland
    /// itself to reject (it shows up in the generated file's `failed`
    /// list instead).
    pub fn parse(text: &str) -> Result<Self, ParseError> {
        let mut modmask = 0u32;
        let mut key: Option<&str> = None;
        for raw in text.split('+') {
            let token = raw.trim();
            if let Some(modifier) = classify_modifier(token) {
                if key.is_some() {
                    return Err(ParseError::ModifierAfterKey);
                }
                modmask |= modifier.bit();
                continue;
            }
            if key.is_some() {
                return Err(ParseError::TwoKeys);
            }
            if token.split_whitespace().count() > 1 {
                return Err(ParseError::KeyHasSpace);
            }
            key = Some(token);
        }
        match key {
            Some(key) if !key.is_empty() => Ok(Self {
                modmask,
                key: key.to_string(),
            }),
            _ => Err(ParseError::MissingKey),
        }
    }

    /// From a live bind's `modmask`/`key` fields — `None` for a bind whose
    /// key is still unknown (an empty `key`: `hyprctl binds -j` reports a
    /// Lua `code:` bind that way, and `keybinds::live_binds::enrich` fills it
    /// in from the plain `hyprctl binds` when it can).
    pub fn from_live(modmask: u32, key: &str) -> Option<Self> {
        (!key.is_empty()).then(|| Self {
            modmask,
            key: key.to_string(),
        })
    }

    /// `N` for a physical-key combo (`code:N`, Hyprland's spelling: lower
    /// case, decimal digits only), `None` for a named key.
    pub fn code(&self) -> Option<u32> {
        key_code(&self.key)
    }

    /// The modifiers set, in canonical order.
    pub fn modifiers(&self) -> Vec<Modifier> {
        CANONICAL_ORDER
            .into_iter()
            .filter(|m| self.modmask & m.bit() != 0)
            .collect()
    }

    /// `SUPER + CTRL + ALT + SHIFT + <key>` (whichever of those, plus
    /// `CAPS`/`MOD2`/`MOD3`/`MOD5`, are actually set), in canonical order —
    /// for disabled-combo display and the first unbind line.
    pub fn canonical_text(&self) -> String {
        combo_text(&self.modifiers(), &self.key)
    }

    /// Every ordering of the modifiers present, as Hyprland bind text —
    /// what `keybinds.lua` writes to unbind every registration of this
    /// combo, whatever order it was originally bound in.
    /// The first element is always [`canonical_text`](Self::canonical_text).
    /// With more than 4 modifiers, only that canonical order is written
    /// (permuting 5–8 modifiers would be hundreds to thousands of lines for
    /// a combo nobody binds in practice).
    pub fn unbind_texts(&self) -> Vec<String> {
        let mods = self.modifiers();
        let orders: Vec<Vec<Modifier>> = if mods.len() > 4 {
            vec![mods]
        } else {
            permutations(&mods)
        };
        let mut seen = std::collections::HashSet::new();
        orders
            .into_iter()
            .map(|order| combo_text(&order, &self.key))
            .filter(|text| seen.insert(text.clone()))
            .collect()
    }
}

fn combo_text(mods: &[Modifier], key: &str) -> String {
    let mut parts: Vec<&str> = mods.iter().map(|m| m.canonical_name()).collect();
    parts.push(key);
    parts.join(" + ")
}

/// `N` of a `code:N` key token (see [`Combo::code`]).
fn key_code(key: &str) -> Option<u32> {
    let digits = key.strip_prefix("code:")?;
    if digits.is_empty() || !digits.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    digits.parse().ok()
}

/// Every ordering of `items` (only ever called with 4 or fewer — see
/// [`Combo::unbind_texts`] — so at most 24 permutations).
fn permutations(items: &[Modifier]) -> Vec<Vec<Modifier>> {
    if items.len() <= 1 {
        return vec![items.to_vec()];
    }
    let mut out = Vec::new();
    for i in 0..items.len() {
        let mut rest = items.to_vec();
        let head = rest.remove(i);
        for mut tail in permutations(&rest) {
            tail.insert(0, head);
            out.push(tail);
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_modifiers_and_key() {
        let combo = Combo::parse("SUPER + SHIFT + L").unwrap();
        assert_eq!(combo.modmask, 65);
        assert_eq!(combo.key, "L");
    }

    #[test]
    fn aliases_give_the_same_modmask() {
        assert_eq!(Combo::parse("MOD4 + L").unwrap().modmask, 64);
        assert_eq!(Combo::parse("CONTROL + L").unwrap().modmask, 4);
        assert_eq!(Combo::parse("WIN + L").unwrap().modmask, 64);
        assert_eq!(Combo::parse("mod4 + l").unwrap().modmask, 64);
    }

    #[test]
    fn a_modifier_after_the_key_is_rejected() {
        assert_eq!(
            Combo::parse("L + SUPER").unwrap_err(),
            ParseError::ModifierAfterKey
        );
    }

    #[test]
    fn two_keys_are_rejected() {
        assert_eq!(Combo::parse("A + B").unwrap_err(), ParseError::TwoKeys);
    }

    #[test]
    fn a_key_with_an_embedded_space_is_rejected() {
        assert_eq!(
            Combo::parse("SUPER + Weird Key").unwrap_err(),
            ParseError::KeyHasSpace
        );
    }

    #[test]
    fn only_modifiers_is_rejected() {
        assert_eq!(
            Combo::parse("SUPER + CTRL").unwrap_err(),
            ParseError::MissingKey
        );
        assert_eq!(Combo::parse("").unwrap_err(), ParseError::MissingKey);
    }

    #[test]
    fn a_bare_key_with_no_modifier_parses() {
        let combo = Combo::parse("F5").unwrap();
        assert_eq!(combo.modmask, 0);
        assert_eq!(combo.key, "F5");
    }

    #[test]
    fn equality_with_a_live_combo_ignores_key_case() {
        assert_eq!(Combo::new(64, "C"), Combo::new(64, "c"));
        assert_ne!(Combo::new(64, "C"), Combo::new(65, "c"));
        assert_ne!(Combo::new(64, "C"), Combo::new(64, "d"));
    }

    #[test]
    fn permutation_counts_match_the_factorial_up_to_four_then_flatten() {
        assert_eq!(Combo::parse("F5").unwrap().unbind_texts().len(), 1);
        assert_eq!(Combo::parse("SUPER + L").unwrap().unbind_texts().len(), 1);
        assert_eq!(
            Combo::parse("SUPER + SHIFT + L")
                .unwrap()
                .unbind_texts()
                .len(),
            2
        );
        assert_eq!(
            Combo::parse("SUPER + CTRL + SHIFT + L")
                .unwrap()
                .unbind_texts()
                .len(),
            6
        );
        assert_eq!(
            Combo::parse("SUPER + CTRL + ALT + SHIFT + L")
                .unwrap()
                .unbind_texts()
                .len(),
            24
        );
        // 5 modifiers: only the canonical order is written.
        let five = Combo::new(1 | 2 | 4 | 8 | 64, "L"); // SHIFT+CAPS+CTRL+ALT+SUPER
        assert_eq!(five.unbind_texts().len(), 1);
        assert_eq!(five.unbind_texts()[0], five.canonical_text());
    }

    #[test]
    fn unbind_texts_starts_with_the_canonical_order() {
        let combo = Combo::parse("SHIFT + SUPER + L").unwrap();
        assert_eq!(combo.canonical_text(), "SUPER + SHIFT + L");
        assert_eq!(combo.unbind_texts()[0], "SUPER + SHIFT + L");
        assert!(combo
            .unbind_texts()
            .contains(&"SHIFT + SUPER + L".to_string()));
    }

    #[test]
    fn from_live_with_an_empty_key_is_none() {
        assert_eq!(Combo::from_live(64, ""), None);
        assert_eq!(Combo::from_live(64, "c"), Some(Combo::new(64, "c")));
    }

    #[test]
    fn a_code_key_reads_its_number() {
        assert_eq!(Combo::parse("SUPER + code:61").unwrap().code(), Some(61));
        assert_eq!(Combo::parse("SUPER + slash").unwrap().code(), None);
        assert_eq!(Combo::new(0, "code:").code(), None);
        assert_eq!(Combo::new(0, "code:1a").code(), None);
        assert_eq!(Combo::new(0, "code:-1").code(), None);
        assert_eq!(Combo::new(0, "CODE:10").code(), None);
        assert_eq!(Combo::new(0, "code:99999999999").code(), None);
    }
}
