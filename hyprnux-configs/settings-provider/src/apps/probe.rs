//! What the Hyprnux base resolved for each role (the base's contract,
//! `hyprland/lib/apps.lua`'s header): one read-only `hyprctl repl`
//! statement, [`STATE_LUA`], whose reply is one `role<TAB>command<TAB>source`
//! line per role of `M.ROLES`, in that order — `command` empty when
//! nothing is installed, `source` one of `settings`, `default`, `none` —
//! or an empty reply when the base isn't loaded. Settings shows it as
//! « Automatic (<app>) ».
//!
//! Settings' `default_apps::probe`, taken over by the utility: its
//! own seam, which a release build ran without Settings' QA rule, is gone.
//! The question goes through [`Compositor::apps_state`], so through
//! `compositor::decide` like every other call of the utility: `Real` only
//! when that rule allows it, a fixture's canned reply (needle
//! `state_text`) in a debug or test build, nothing at all for `Refuse`.

use std::collections::BTreeMap;

use super::APP_ROLES;
use crate::compositor::Compositor;

/// `hyprctl repl`'s argument: reads the base's state, never a reload or a
/// dispatch.
pub const STATE_LUA: &str = r#"return hyprnux and hyprnux.lib.apps.state_text() or """#;

/// Where the base's command for a role came from.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum StateSource {
    /// Settings' own `settings.lua` choice.
    Settings,
    /// The first installed candidate.
    Default,
    /// Nothing installed.
    None,
}

impl StateSource {
    /// The word the reply and the answer use.
    pub fn word(self) -> &'static str {
        match self {
            Self::Settings => "settings",
            Self::Default => "default",
            Self::None => "none",
        }
    }
}

/// One role's line.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RoleState {
    /// Empty when nothing is installed.
    pub command: String,
    pub source: StateSource,
}

/// What the probe read.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum BaseState {
    /// The base isn't loaded (an empty reply).
    NoBase,
    /// Every role's line.
    Loaded(BTreeMap<&'static str, RoleState>),
}

impl BaseState {
    /// The base's command for `role`, when it has one.
    #[cfg(test)]
    pub fn command(&self, role: &str) -> Option<&str> {
        match self {
            Self::NoBase => None,
            Self::Loaded(roles) => roles
                .get(role)
                .map(|state| state.command.as_str())
                .filter(|command| !command.is_empty()),
        }
    }
}

/// The base's state, `None` when there is no answer: outside a Hyprland
/// session (nothing is asked), refused, the call failed, a legacy `.conf`
/// session, or a reply that doesn't fit the contract.
pub fn read(compositor: &Compositor, in_session: bool) -> Option<BaseState> {
    if !in_session {
        return None;
    }
    compositor
        .apps_state()
        .ok()
        .and_then(|reply| parse_state(&reply))
}

/// [`STATE_LUA`]'s reply, read strictly: empty (or `nil`) is
/// [`BaseState::NoBase`]; otherwise exactly one line per role of
/// [`APP_ROLES`], in order, each `role<TAB>command<TAB>source` with no
/// control character in `command`. Anything else is `None`, whole.
pub fn parse_state(reply: &str) -> Option<BaseState> {
    let trimmed = reply.trim_end_matches('\n');
    if trimmed.trim().is_empty() || trimmed.trim() == "nil" {
        return Some(BaseState::NoBase);
    }
    let lines: Vec<&str> = trimmed.split('\n').collect();
    if lines.len() != APP_ROLES.len() {
        return None;
    }
    let mut roles = BTreeMap::new();
    for (line, role) in lines.iter().zip(APP_ROLES) {
        let mut fields = line.split('\t');
        let (Some(name), Some(command), Some(source), None) =
            (fields.next(), fields.next(), fields.next(), fields.next())
        else {
            return None;
        };
        if name != role || command.chars().any(char::is_control) {
            return None;
        }
        let source = match source {
            "settings" => StateSource::Settings,
            "default" => StateSource::Default,
            "none" => StateSource::None,
            _ => return None,
        };
        if (source == StateSource::None) != command.is_empty() {
            return None;
        }
        roles.insert(
            role,
            RoleState {
                command: command.to_string(),
                source,
            },
        );
    }
    Some(BaseState::Loaded(roles))
}

#[cfg(test)]
pub(crate) mod tests {
    use std::path::PathBuf;

    use super::*;
    use crate::compositor::FixtureCommands;

    /// A reply naming `commands` (role → command, `default` source), every
    /// other role with nothing installed.
    pub(crate) fn reply(commands: &[(&str, &str)]) -> String {
        APP_ROLES
            .iter()
            .map(|role| match commands.iter().find(|(r, _)| r == role) {
                Some((_, command)) => format!("{role}\t{command}\tdefault"),
                None => format!("{role}\t\tnone"),
            })
            .collect::<Vec<_>>()
            .join("\n")
    }

    /// A fake compositor answering the probe with `reply`.
    fn answering(reply: &str) -> Compositor {
        Compositor::fixture(PathBuf::new(), true).with_commands(FixtureCommands {
            replies: vec![("state_text".to_string(), reply.to_string())],
            ..FixtureCommands::default()
        })
    }

    /// A refusal, a failed call and no session answer nothing; outside a
    /// session nothing is even asked.
    #[test]
    fn a_refusal_or_no_session_answers_nothing() {
        assert_eq!(read(&Compositor::Refuse, true), None);
        let failing = Compositor::fixture(PathBuf::new(), true).with_commands(FixtureCommands {
            fail: Some("state_text".to_string()),
            ..FixtureCommands::default()
        });
        assert_eq!(read(&failing, true), None);
        let fake = answering(&reply(&[("terminal", "foot")]));
        assert_eq!(read(&fake, false), None);
        assert!(fake.command_log().is_empty(), "nothing asked");
    }

    /// The question is the one `repl` statement, and its reply is read.
    #[test]
    fn the_reply_follows_the_contract() {
        let text = reply(&[("terminal", "foot"), ("browser", "zen-browser -P Work")]) + "\n";
        let Some(BaseState::Loaded(roles)) = parse_state(&text) else {
            panic!("{text:?}");
        };
        assert_eq!(roles.len(), APP_ROLES.len());
        assert_eq!(roles["browser"].command, "zen-browser -P Work");
        assert_eq!(roles["browser"].source, StateSource::Default);
        assert_eq!(roles["taskManager"].source, StateSource::None);
        let fake = answering(&text);
        let state = read(&fake, true).unwrap();
        assert_eq!(state.command("terminal"), Some("foot"));
        assert_eq!(state.command("taskManager"), None);
        assert_eq!(
            fake.command_log(),
            [vec!["/usr/bin/hyprctl", "repl", STATE_LUA]]
        );
        assert_eq!(parse_state(""), Some(BaseState::NoBase));
        assert_eq!(parse_state("nil\n"), Some(BaseState::NoBase));
        assert_eq!(BaseState::NoBase.command("terminal"), None);
    }

    #[test]
    fn anything_else_is_no_answer() {
        let good = reply(&[("terminal", "foot")]);
        let swap = |from: &str, to: &str| good.replacen(from, to, 1);
        for bad in [
            "garbage".to_string(),
            "true".to_string(),
            good.lines().skip(1).collect::<Vec<_>>().join("\n"),
            format!("{good}\nextra\tx\tdefault"),
            swap("terminal\tfoot\tdefault", "fileManager\tfoot\tdefault"),
            swap("terminal\tfoot\tdefault", "terminal\tfoot\tchosen"),
            swap("terminal\tfoot\tdefault", "terminal\tfoot"),
            swap("terminal\tfoot\tdefault", "terminal\tfoot\tdefault\tmore"),
            swap("terminal\tfoot\tdefault", "terminal\t\tdefault"),
            swap("terminal\tfoot\tdefault", "terminal\tfoot\tnone"),
            swap("terminal\tfoot\tdefault", "terminal\tfo\u{1b}ot\tdefault"),
        ] {
            assert_eq!(parse_state(&bad), None, "{bad:?}");
        }
    }
}
