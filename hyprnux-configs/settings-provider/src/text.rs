//! A text a row shows, as `state` sends it to Settings: the manifest-text
//! form (`"$settings.keybinds.rejected"` for a catalog string, the literal
//! text otherwise, a leading `$` escaped as `$$`), and the arguments of a
//! catalog string. Settings resolves it in the person's language; this
//! utility never translates anything. The same building calls as
//! `hyprnux-settings`' `live::LiveText`, so the engine's rows read alike.

use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct LiveText {
    /// Manifest-text form: `"$key"`, or the literal text with a leading
    /// `$` escaped as `$$`.
    pub text: String,
    /// `{{name}}` arguments of a catalog string.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub args: BTreeMap<String, LiveText>,
    /// A pluralized catalog string's count.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub count: Option<f64>,
}

impl LiveText {
    /// The catalog string `key` (`"settings.keybinds.rejected"`).
    pub fn key(key: &str) -> Self {
        Self {
            text: format!("${key}"),
            args: BTreeMap::new(),
            count: None,
        }
    }

    /// `text` shown exactly as it is, even when it starts with `$`.
    pub fn literal(text: impl Into<String>) -> Self {
        let text = text.into();
        let text = if text.starts_with('$') {
            format!("${text}")
        } else {
            text
        };
        Self {
            text,
            args: BTreeMap::new(),
            count: None,
        }
    }

    /// Adds the argument `name`.
    pub fn with(mut self, name: &str, arg: LiveText) -> Self {
        self.args.insert(name.to_string(), arg);
        self
    }

    /// A pluralized catalog string's count.
    pub fn with_count(mut self, count: f64) -> Self {
        self.count = Some(count);
        self
    }

    /// The catalog key this text shows, if it is one.
    pub fn catalog_key(&self) -> Option<&str> {
        match self.text.strip_prefix('$') {
            Some(rest) if !rest.starts_with('$') => Some(rest),
            _ => None,
        }
    }

    /// The text in plain English for `dump`: a catalog string shows as its
    /// key, arguments after it.
    pub fn plain(&self) -> String {
        let base = match self.catalog_key() {
            Some(key) => key.to_string(),
            None => self
                .text
                .strip_prefix('$')
                .unwrap_or(&self.text)
                .to_string(),
        };
        if self.args.is_empty() {
            base
        } else {
            let args: Vec<String> = self
                .args
                .iter()
                .map(|(name, arg)| format!("{name}={}", arg.plain()))
                .collect();
            format!("{base}({})", args.join(", "))
        }
    }
}

#[cfg(test)]
mod tests {
    use super::LiveText;

    #[test]
    fn keys_and_literals_keep_the_manifest_form() {
        assert_eq!(LiveText::key("a.b").text, "$a.b");
        assert_eq!(LiveText::key("a.b").catalog_key(), Some("a.b"));
        assert_eq!(LiveText::literal("$5").text, "$$5");
        assert_eq!(LiveText::literal("$5").catalog_key(), None);
        assert_eq!(LiveText::literal("$5").plain(), "$5");
        let text = LiveText::key("m").with("mode", LiveText::literal("resize"));
        assert_eq!(
            serde_json::to_string(&text).unwrap(),
            r#"{"text":"$m","args":{"mode":{"text":"resize"}}}"#
        );
    }
}
