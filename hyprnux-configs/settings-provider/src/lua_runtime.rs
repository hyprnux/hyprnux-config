//! The runtime literals the input engine hands Hyprland's Lua while it
//! runs (`hyprctl repl`, `hyprctl eval`): `hyprnux-settings`'
//! `config::lua_formatter::{runtime_literal, runtime_field, runtime_name,
//! runtime_key}`, with the three refusals of its `config::formatter::
//! FormatError` they give, taken over with the pointing and gestures
//! engine. The quoting is [`crate::lua::lua_quote`].

use crate::lua::lua_quote;

/// Why a runtime literal was refused (Settings' `FormatError`, the three
/// refusals the runtime literals give).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FormatError {
    /// The field takes a number and the value isn't one.
    NotANumber,
    /// A control character (a newline, a carriage return, any other C0
    /// one, DEL or C1) in the key or the value: never part of a config
    /// line, and a newline or a carriage return would start a line of its
    /// own ([`refuse_control_characters`]).
    ControlCharacter,
    /// A Lua table key that isn't a plain Lua name: it is written bare.
    NotAName,
}

impl std::fmt::Display for FormatError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(match self {
            Self::NotANumber => "this field takes a number",
            Self::ControlCharacter => "a control character is never written",
            Self::NotAName => "a Lua field name is a plain name",
        })
    }
}

/// [`FormatError::ControlCharacter`] when one of `texts` holds a control
/// character: a text formatter's key and value never do.
pub(crate) fn refuse_control_characters(texts: &[&str]) -> Result<(), FormatError> {
    if texts.iter().any(|text| text.chars().any(char::is_control)) {
        Err(FormatError::ControlCharacter)
    } else {
        Ok(())
    }
}

/// Whether `name` is a plain Lua name (letters, digits and `_`, not
/// starting with a digit, not a reserved word): a table key written bare
/// is nothing else, or it would be Lua code or a syntax error.
fn is_lua_name(name: &str) -> bool {
    const RESERVED: [&str; 22] = [
        "and", "break", "do", "else", "elseif", "end", "false", "for", "function", "goto", "if",
        "in", "local", "nil", "not", "or", "repeat", "return", "then", "true", "until", "while",
    ];
    let mut chars = name.chars();
    chars
        .next()
        .is_some_and(|c| c.is_ascii_alphabetic() || c == '_')
        && chars.all(|c| c.is_ascii_alphanumeric() || c == '_')
        && !RESERVED.contains(&name)
}

/// `text` (trimmed) as a Lua numeric literal, else `None`: an optional
/// sign, digits with at most one dot (`1`, `1.5`, `1.`, `.5`), and, when
/// `fractional`, an optional exponent (`1e3`, `2.0E-1`); only an integer
/// (an optional sign and digits) otherwise. Nothing else: no hex, `nan`,
/// `inf`, space or Lua. A leading `+` is dropped, as Lua has no unary plus.
fn numeric_literal(text: &str, fractional: bool) -> Option<String> {
    let text = text.trim();
    let (negative, unsigned) = match *text.as_bytes().first()? {
        b'-' => (true, &text[1..]),
        b'+' => (false, &text[1..]),
        _ => (false, text),
    };
    let digits = |s: &str| s.bytes().take_while(u8::is_ascii_digit).count();
    let int_len = digits(unsigned);
    let mut rest = &unsigned[int_len..];
    let mut mantissa_digits = int_len;
    if fractional {
        if let Some(after_dot) = rest.strip_prefix('.') {
            let frac_len = digits(after_dot);
            mantissa_digits += frac_len;
            rest = &after_dot[frac_len..];
        }
        if let Some(after_e) = rest.strip_prefix(['e', 'E']) {
            let exponent = after_e.strip_prefix(['+', '-']).unwrap_or(after_e);
            let exp_len = digits(exponent);
            if exp_len == 0 {
                return None;
            }
            rest = &exponent[exp_len..];
        }
    }
    if mantissa_digits == 0 || !rest.is_empty() {
        return None;
    }
    Some(if negative {
        format!("-{unsigned}")
    } else {
        unsigned.to_string()
    })
}

/// One value of a table Settings hands to Hyprland's Lua while it runs
/// (`hyprctl repl`, `hyprctl eval`): data, never code.
#[derive(Debug, Clone, Copy, PartialEq)]
pub(crate) enum RuntimeValue<'a> {
    Bool(bool),
    /// A finite number.
    Number(f64),
    /// A text without a control character.
    Text(&'a str),
}

/// `value` as the Lua literal [`runtime_field`] writes, or why it can't
/// be one: a number that isn't finite ([`FormatError::NotANumber`]), a
/// text with a control character ([`FormatError::ControlCharacter`],
/// refused before [`lua_quote`] runs, which would let a NUL or an ESC
/// through as it is).
pub(crate) fn runtime_literal(value: RuntimeValue<'_>) -> Result<String, FormatError> {
    match value {
        RuntimeValue::Bool(on) => Ok(on.to_string()),
        RuntimeValue::Number(number) if number.is_finite() => {
            let number = if number == 0.0 { 0.0 } else { number };
            numeric_literal(&number.to_string(), true).ok_or(FormatError::NotANumber)
        }
        RuntimeValue::Number(_) => Err(FormatError::NotANumber),
        RuntimeValue::Text(text) => {
            refuse_control_characters(&[text])?;
            Ok(lua_quote(text))
        }
    }
}

/// One field of a runtime table as `name = literal`: the same guards as
/// Settings' `table_field`, for the values a runtime table holds. `name` is a
/// plain Lua name ([`is_lua_name`]), the value a [`runtime_literal`].
pub(crate) fn runtime_field(name: &str, value: RuntimeValue<'_>) -> Result<String, FormatError> {
    Ok(format!(
        "{} = {}",
        runtime_name(name)?,
        runtime_literal(value)?
    ))
}

/// `name` when it is a plain Lua name ([`is_lua_name`]), the key a
/// runtime table's field is written under bare: a nested table's too.
pub(crate) fn runtime_name(name: &str) -> Result<&str, FormatError> {
    if is_lua_name(name) {
        Ok(name)
    } else {
        Err(FormatError::NotAName)
    }
}

/// A runtime table's key that isn't a plain name (a device's name) as
/// `["text"]`, refused with a control character in it.
pub(crate) fn runtime_key(text: &str) -> Result<String, FormatError> {
    Ok(format!("[{}]", runtime_literal(RuntimeValue::Text(text))?))
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A runtime table takes data only: a hostile text with a quote, a
    /// backslash, a newline and a NUL is refused whole (never quoted with
    /// the NUL in it); one without a control character is escaped
    /// exactly; a number that isn't finite and a name that isn't a plain
    /// Lua name are refused.
    #[test]
    fn a_runtime_table_takes_data_only() {
        let hostile = "a\"b\\c\nd\0e";
        for text in [hostile, "\0", "esc\u{1b}[2J", "del\u{7f}", "c1\u{85}"] {
            assert_eq!(
                runtime_literal(RuntimeValue::Text(text)),
                Err(FormatError::ControlCharacter),
                "{text:?}"
            );
            assert_eq!(runtime_key(text), Err(FormatError::ControlCharacter));
            assert_eq!(
                runtime_field("name", RuntimeValue::Text(text)),
                Err(FormatError::ControlCharacter)
            );
        }
        assert_eq!(
            runtime_literal(RuntimeValue::Text("a\"b\\c")).unwrap(),
            r#""a\"b\\c""#
        );
        assert_eq!(runtime_key("x\"]=os").unwrap(), r#"["x\"]=os"]"#);
        for number in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
            assert_eq!(
                runtime_literal(RuntimeValue::Number(number)),
                Err(FormatError::NotANumber)
            );
        }
        assert_eq!(runtime_literal(RuntimeValue::Number(-0.0)).unwrap(), "0");
        assert_eq!(
            runtime_literal(RuntimeValue::Number(0.0000001)).unwrap(),
            "0.0000001"
        );
        assert_eq!(runtime_literal(RuntimeValue::Number(-1.5)).unwrap(), "-1.5");
        assert_eq!(runtime_literal(RuntimeValue::Bool(true)).unwrap(), "true");
        for name in ["end", "a.b", "a b", "1a", "", "x=1"] {
            assert_eq!(
                runtime_field(name, RuntimeValue::Bool(true)),
                Err(FormatError::NotAName),
                "{name:?}"
            );
        }
        assert_eq!(
            runtime_field("accel_profile", RuntimeValue::Text("custom 1 0 0.13")).unwrap(),
            "accel_profile = \"custom 1 0 0.13\""
        );
    }
}
