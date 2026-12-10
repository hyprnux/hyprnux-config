//! `shortcuts.d` catalogs: the actions a package (the shell,
//! this app itself…) offers, either pre-bound (its own module binds them
//! and reads Settings' overrides) or pick-only (offered in the "Add a
//! shortcut…" form).
//!
//! Discovery mirrors Settings' `manifest::loader::discovery_paths`: the
//! same root order (without its dev tier: this utility is installed, and a
//! source checkout's trees are given on the command line), the same
//! first-match-by-name dedup rule (here, by `source` rather than by
//! manifest id), the same sorted walk.

use std::collections::HashSet;
use std::path::{Path, PathBuf};

use super::combo::Combo;
use crate::files::{Tier, TieredRoot, Visited};

/// Exactly one of a catalog action's `global`/`dispatch`/`app`.
#[derive(Debug, Clone, PartialEq)]
pub enum Dispatch {
    /// `hl.dsp.global(<name>)`.
    Global(String),
    /// `hl.dsp.<fn>(<args>)` — `fn` is dotted (`"window.close"`), checked
    /// against [`is_allowed_fn`] (the compiled-in dispatcher
    /// namespace) at load time.
    Fn {
        fn_name: String,
        args: serde_json::Value,
    },
    /// `"app": "<role>"` (one of [`ALLOWED_APP_ROLES`]): launches
    /// whatever the user's default app is for that role, through the
    /// Hyprnux base's `hyprnux.lib.apps.command(role)`. `generate.rs` emits it guarded by
    /// `if hyprnux then … end`, so a non-Hyprnux Lua config still loads.
    App(String),
}

/// One action a catalog offers.
#[derive(Debug, Clone, PartialEq)]
pub struct CatalogAction {
    pub id: String,
    /// A `$key` (or literal) label, resolved by the ordinary i18n catalogs
    /// — kept as-is here; resolving it is the renderer's job.
    pub label: String,
    pub dispatch: Dispatch,
    /// Non-empty together with [`Self::description`] means this action is
    /// **pre-bound**: the package's own module binds it and reads
    /// Settings' overrides, so it gets a "Hyprnux" row.
    pub defaults: Vec<String>,
    pub description: Option<String>,
    pub is_modifier_tap: bool,
    /// `"prebound": true`: pre-bound even with no `defaults` — the
    /// package's own module binds it on whatever keys the user's override
    /// gives it, and on nothing until then. Only loaded together with a
    /// `description` and without a `kind` (anything else is dropped, see
    /// [`ProblemKind::PreboundWithoutDescription`]/
    /// [`ProblemKind::PreboundWithKind`]).
    pub prebound: bool,
    /// `"flags": […]`: each one becomes `name = true` in the
    /// emitted `bind(...)` opts table, in this declared order. Validated
    /// against [`ALLOWED_FLAGS`] at load time — never anything else, and
    /// never a duplicate.
    pub flags: Vec<String>,
}

impl CatalogAction {
    /// Pre-bound: the package's own module binds this action — on its
    /// `defaults`, or, for a `prebound` one with none, on the user's own
    /// keys once set — so it gets a "Hyprnux" row rather than only being
    /// offered in the "Add a shortcut…" picker.
    pub fn is_pre_bound(&self) -> bool {
        self.description.is_some() && (!self.defaults.is_empty() || self.prebound)
    }
}

/// One member of a [`Family`]:
/// `n` (its position, e.g. the workspace number) and its own combo.
#[derive(Debug, Clone, PartialEq)]
pub struct FamilyMember {
    pub n: u32,
    pub combo: String,
}

/// A `families[]` entry: a locked, read-only row
/// standing in for several same-shaped Lua-only binds (e.g. "Go to
/// workspace 1".."10") that share every modifier and differ only by key —
/// `editable: true` isn't supported yet (rejected at load time, see
/// [`ProblemKind::FamilyNotEditable`]), so every loaded [`Family`] here is
/// implicitly `editable: false`.
#[derive(Debug, Clone, PartialEq)]
pub struct Family {
    pub id: String,
    /// The template `description`, containing exactly one `{n}` — e.g.
    /// `"Workspace: Go to workspace {n}"`. Its prefix before `": "` is this
    /// family's category (`rows::category_from_description`), the same
    /// rule as an ordinary action's `description`.
    pub description: String,
    /// A `$key` (or literal) label, resolved the same way as a
    /// [`CatalogAction::label`].
    pub label: String,
    /// In `n` order for a family [`parse_family`] built (regardless of the
    /// catalog's own declaration order) — code building one directly (a
    /// test, say) is responsible for its own order; `rows.rs`'s own
    /// consumers re-sort defensively rather than trust this alone. At
    /// least two, each with a unique `n` and a
    /// combo sharing every other member's modifiers.
    pub members: Vec<FamilyMember>,
}

/// One `shortcuts.d/*.json` file.
#[derive(Debug, Clone, PartialEq)]
pub struct Catalog {
    pub source: String,
    pub actions: Vec<CatalogAction>,
    /// `families[]`, alongside `actions[]`.
    pub families: Vec<Family>,
}

/// Every loaded catalog, deduplicated by `source` (first found wins, same
/// rule as `manifest::loader::discover`).
#[derive(Debug, Clone, Default)]
pub struct Catalogs {
    pub sources: Vec<Catalog>,
}

impl Catalogs {
    pub fn action(&self, source: &str, id: &str) -> Option<&CatalogAction> {
        self.sources
            .iter()
            .find(|c| c.source == source)?
            .actions
            .iter()
            .find(|a| a.id == id)
    }

    /// Every pre-bound action, catalog by catalog, action by action, in
    /// discovery/file order (the "Hyprnux" rows come in
    /// catalog order). An `app` kind is included: the base
    /// binds it through `hyprnux.lib.apps.command`.
    pub fn pre_bound(&self) -> impl Iterator<Item = (&Catalog, &CatalogAction)> {
        self.sources
            .iter()
            .flat_map(|catalog| catalog.actions.iter().map(move |action| (catalog, action)))
            .filter(|(_, action)| action.is_pre_bound())
    }

    /// Every action with a dispatcher that isn't a `modifierTap` (an `app`
    /// kind included) — the "Add a shortcut…" form's `actions`
    /// options, and the `catalog` action type's own
    /// resolution check (the tests'; `state` sends each action's
    /// `pickable`).
    #[cfg(test)]
    pub fn pickable(&self) -> impl Iterator<Item = (&Catalog, &CatalogAction)> {
        self.sources
            .iter()
            .flat_map(|catalog| catalog.actions.iter().map(move |action| (catalog, action)))
            .filter(|(_, action)| !action.is_modifier_tap)
    }

    /// Every declared family, catalog by catalog, family by family, in
    /// discovery/file order — every loaded
    /// [`Family`] is already structurally valid ([`parse_family`] dropped
    /// the rest at load time), so unlike [`Self::pre_bound`] this needs no
    /// further filter.
    pub fn families(&self) -> impl Iterator<Item = (&Catalog, &Family)> {
        self.sources
            .iter()
            .flat_map(|catalog| catalog.families.iter().map(move |family| (catalog, family)))
    }
}

/// The Lua dispatcher namespace `hl.dispatch`'s own `setFn` table exposes.
/// An unknown `dispatch.fn` would raise and abort the whole
/// generated file, so it's rejected at load time instead, with a warning.
const ALLOWED_FN_PREFIXES: &[&str] = &["window.", "workspace.", "group.", "cursor."];
const ALLOWED_FN_EXACT: &[&str] = &[
    "focus",
    "exec_cmd",
    "global",
    "layout",
    "submap",
    "dpms",
    "pass",
    "send_shortcut",
];

/// Whether `name` is safe to splice unquoted into `hl.dsp.<name>(...)`
/// (`generate.rs::dispatch_lua`): either one of [`ALLOWED_FN_EXACT`], or one
/// of [`ALLOWED_FN_PREFIXES`] followed by a bare Lua identifier — never a
/// dot, paren, quote, space or anything else that could close the call and
/// start new Lua statements. This doesn't (and, from this crate alone,
/// can't) prove the suffix names a *real* dispatcher function — only that
/// it can't be anything other than one, closing the injection a catalog's
/// `dispatch.fn` would otherwise splice straight into generated code; a
/// prefix-matching but nonexistent function still fails at `hl.bind` time
/// instead (recorded in `state.failed`, not aborting the file).
fn is_allowed_fn(name: &str) -> bool {
    if ALLOWED_FN_EXACT.contains(&name) {
        return true;
    }
    ALLOWED_FN_PREFIXES
        .iter()
        .any(|prefix| name.strip_prefix(prefix).is_some_and(is_lua_identifier))
}

/// `^[a-zA-Z_][a-zA-Z0-9_]*$` and non-empty — a bare Lua identifier, with no
/// further dots, parens, quotes or whitespace.
fn is_lua_identifier(s: &str) -> bool {
    let mut chars = s.chars();
    matches!(chars.next(), Some(c) if c.is_ascii_alphabetic() || c == '_')
        && chars.all(|c| c.is_ascii_alphanumeric() || c == '_')
}

/// A catalog action's `flags`: exactly the 13 booleans
/// Hyprland v0.56.2's Lua `bind()` reads, per its own source
/// (`src/config/lua/bindings/LuaBindingsToplevel.cpp:188-249` @efb5099) —
/// not the stub `/usr/share/hypr/stubs/hl.meta.lua`, which omits
/// `auto_consuming`. Anything else (or a repeat) drops the action, the same
/// way an unknown `dispatch.fn` does.
const ALLOWED_FLAGS: &[&str] = &[
    "repeating",
    "locked",
    "release",
    "non_consuming",
    "auto_consuming",
    "transparent",
    "ignore_mods",
    "dont_inhibit",
    "long_press",
    "submap_universal",
    "click",
    "drag",
    "allow_input_capture",
];

/// `"app": "<role>"`, one of a fixed list. An unknown role drops
/// the action, the same way an unknown `flags` entry does.
/// One list on the Rust side: the default-apps roles of
/// `hyprnux-settings`' `hyprland_settings`, copied in
/// [`crate::names::APP_ROLES`] and checked against the base's `M.ROLES`.
const ALLOWED_APP_ROLES: &[&str] = &crate::names::APP_ROLES;

/// Why [`parse_catalog`] dropped an action — printed to stderr there (the
/// app's own load-time behavior, unchanged), and returned so
/// `checker::check` can report the very same problems as `--check-
/// shortcuts` errors without a second copy of the parsing rules.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ProblemKind {
    /// None, or more than one, of `global`/`dispatch`/`app`.
    DispatchArity,
    /// A `dispatch.fn` outside [`is_allowed_fn`].
    UnknownDispatchFn,
    /// An `app` role outside [`ALLOWED_APP_ROLES`].
    UnknownAppRole,
    /// A `flags` entry outside [`ALLOWED_FLAGS`].
    UnknownFlag,
    /// The same `flags` entry named twice.
    DuplicateFlag,
    /// A family's `description` doesn't contain exactly one `{n}`.
    FamilyBadTemplate,
    /// Two of a family's `members` don't share the same modifiers.
    FamilyMixedModifiers,
    /// Two of a family's `members` repeat the same `n`.
    FamilyDuplicateMember,
    /// A family has fewer than two `members`.
    FamilyTooFewMembers,
    /// A member's `combo` doesn't parse at all.
    FamilyInvalidCombo,
    /// A family declares `"editable": true` — not supported yet.
    FamilyNotEditable,
    /// A `families[]` entry doesn't match the expected shape at all (e.g. a
    /// missing `label`, `"n"` not a number, a member with no `combo`) —
    /// dropped the same way a structurally invalid one is, rather than
    /// failing the whole file the way a top-level `RawCatalog` shape error
    /// still does (that one isn't recoverable per-entry).
    FamilyMalformed,
    /// A family id repeats another family's, or an action's, id in the very
    /// same file (the same-file half of a family id's uniqueness — the
    /// part a single file's own already-parsed data settles on its own,
    /// unlike the cross-source half `checker::check_family_ids` still
    /// owns).
    DuplicateFamilyId,
    /// `"prebound": true` with no `description`: a pre-bound row is
    /// matched to its live bind by that description, so it can't be one.
    PreboundWithoutDescription,
    /// `"prebound": true` together with a `kind`: the base hands every
    /// `kind` action back to its own package unbound, so keys the user
    /// sets in Settings would never be bound (and a `modifierTap` row
    /// offers no key field at all).
    PreboundWithKind,
}

/// One action [`parse_catalog`] dropped, and why.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Problem {
    pub action_id: String,
    pub kind: ProblemKind,
    pub message: String,
}

/// The first invalid `flags` entry, if any — unknown before duplicate, in
/// list order, so the reported problem always names the first entry that's
/// wrong.
fn invalid_flags(action_id: &str, flags: &[String]) -> Option<Problem> {
    let mut seen = HashSet::new();
    for flag in flags {
        if !ALLOWED_FLAGS.contains(&flag.as_str()) {
            return Some(Problem {
                action_id: action_id.to_string(),
                kind: ProblemKind::UnknownFlag,
                message: format!("action {action_id:?} has an unknown flag {flag:?}"),
            });
        }
        if !seen.insert(flag.as_str()) {
            return Some(Problem {
                action_id: action_id.to_string(),
                kind: ProblemKind::DuplicateFlag,
                message: format!("action {action_id:?} has a duplicate flag {flag:?}"),
            });
        }
    }
    None
}

/// Why an action's `"prebound": true` can't hold, if it can't: it needs a
/// `description` (the row's live bind is matched by it) and no `kind` (the
/// base never binds a `kind` action on keys from an override). `false`, or
/// no `prebound` at all, is always fine.
fn invalid_prebound(
    action_id: &str,
    prebound: bool,
    description: Option<&str>,
    kind: Option<&str>,
) -> Option<Problem> {
    if !prebound {
        return None;
    }
    let problem = |kind: ProblemKind, message: String| Problem {
        action_id: action_id.to_string(),
        kind,
        message,
    };
    if description.is_none() {
        return Some(problem(
            ProblemKind::PreboundWithoutDescription,
            format!("action {action_id:?} is \"prebound\" but has no description"),
        ));
    }
    if let Some(kind) = kind {
        return Some(problem(
            ProblemKind::PreboundWithKind,
            format!(
                "action {action_id:?} is \"prebound\" but has kind {kind:?}, whose keys \
                 Settings can't set"
            ),
        ));
    }
    None
}

#[derive(Debug, serde::Deserialize)]
struct RawCatalog {
    source: String,
    #[serde(default)]
    actions: Vec<RawAction>,
    /// The families' data. Kept as raw JSON, not
    /// `Vec<RawFamily>`: converting each entry on its own (in
    /// [`parse_catalog`]) means one malformed family — a hyprnux-configs
    /// contribution this crate doesn't control the shape of — drops just
    /// that entry instead of failing `serde_json::from_str` for the whole
    /// file, actions included.
    #[serde(default)]
    families: Vec<serde_json::Value>,
}

#[derive(Debug, serde::Deserialize)]
struct RawFamily {
    id: String,
    description: String,
    label: String,
    #[serde(default)]
    members: Vec<RawMember>,
    #[serde(default)]
    editable: bool,
}

#[derive(Debug, serde::Deserialize)]
struct RawMember {
    n: u32,
    combo: String,
}

#[derive(Debug, serde::Deserialize)]
struct RawAction {
    id: String,
    label: String,
    #[serde(default)]
    global: Option<String>,
    #[serde(default)]
    dispatch: Option<RawDispatch>,
    #[serde(default)]
    app: Option<String>,
    #[serde(default)]
    defaults: Vec<String>,
    #[serde(default)]
    description: Option<String>,
    #[serde(default)]
    kind: Option<String>,
    #[serde(default)]
    flags: Vec<String>,
    #[serde(default)]
    prebound: bool,
}

#[derive(Debug, serde::Deserialize)]
struct RawDispatch {
    #[serde(rename = "fn")]
    fn_name: String,
    #[serde(default)]
    args: serde_json::Value,
}

/// Parses one `shortcuts.d/*.json` file's already-read text. Drops (with a
/// warning on stderr) an action naming none or more than one of
/// `global`/`dispatch`/`app`, a `dispatch.fn` outside [`is_allowed_fn`], an
/// `app` outside [`ALLOWED_APP_ROLES`], or an unknown/duplicate `flags`
/// entry — the rest of the catalog still loads (one bad action shouldn't
/// hide every other one). Every dropped action is also returned as a
/// [`Problem`], the exact same reason as the stderr warning, so
/// `checker::check` (`check-shortcuts`) can report it as an error without
/// re-implementing this validation.
pub(crate) fn parse_catalog(
    source_path: &Path,
    text: &str,
) -> Result<(Catalog, Vec<Problem>), String> {
    let raw: RawCatalog = serde_json::from_str(text).map_err(|e| e.to_string())?;
    let mut actions = Vec::new();
    let mut problems = Vec::new();
    for action in raw.actions {
        let arity = [
            action.global.is_some(),
            action.dispatch.is_some(),
            action.app.is_some(),
        ]
        .into_iter()
        .filter(|present| *present)
        .count();
        if arity != 1 {
            let problem = Problem {
                action_id: action.id.clone(),
                kind: ProblemKind::DispatchArity,
                message: format!(
                    "action {:?} must have exactly one of global/dispatch/app",
                    action.id
                ),
            };
            eprintln!(
                "hyprnux-hyprland-settings: {}: {}, dropped",
                source_path.display(),
                problem.message
            );
            problems.push(problem);
            continue;
        }
        let dispatch = if let Some(global) = action.global {
            Dispatch::Global(global)
        } else if let Some(dispatch) = action.dispatch {
            if !is_allowed_fn(&dispatch.fn_name) {
                let problem = Problem {
                    action_id: action.id.clone(),
                    kind: ProblemKind::UnknownDispatchFn,
                    message: format!(
                        "action {:?} names an unknown dispatch.fn {:?}",
                        action.id, dispatch.fn_name
                    ),
                };
                eprintln!(
                    "hyprnux-hyprland-settings: {}: {}, dropped",
                    source_path.display(),
                    problem.message
                );
                problems.push(problem);
                continue;
            }
            Dispatch::Fn {
                fn_name: dispatch.fn_name,
                args: dispatch.args,
            }
        } else {
            // `arity == 1` guarantees exactly one of the three is set.
            let role = action.app.expect("app is the only field left set");
            if !ALLOWED_APP_ROLES.contains(&role.as_str()) {
                let problem = Problem {
                    action_id: action.id.clone(),
                    kind: ProblemKind::UnknownAppRole,
                    message: format!(
                        "action {:?} names an unknown app role {:?}",
                        action.id, role
                    ),
                };
                eprintln!(
                    "hyprnux-hyprland-settings: {}: {}, dropped",
                    source_path.display(),
                    problem.message
                );
                problems.push(problem);
                continue;
            }
            Dispatch::App(role)
        };
        if let Some(problem) = invalid_flags(&action.id, &action.flags) {
            eprintln!(
                "hyprnux-hyprland-settings: {}: {}, dropped",
                source_path.display(),
                problem.message
            );
            problems.push(problem);
            continue;
        }
        if let Some(problem) = invalid_prebound(
            &action.id,
            action.prebound,
            action.description.as_deref(),
            action.kind.as_deref(),
        ) {
            eprintln!(
                "hyprnux-hyprland-settings: {}: {}, dropped",
                source_path.display(),
                problem.message
            );
            problems.push(problem);
            continue;
        }
        actions.push(CatalogAction {
            id: action.id,
            label: action.label,
            dispatch,
            defaults: action.defaults,
            description: action.description,
            is_modifier_tap: action.kind.as_deref() == Some("modifierTap"),
            flags: action.flags,
            prebound: action.prebound,
        });
    }
    let mut families: Vec<Family> = Vec::new();
    for family_value in raw.families {
        // Best-effort id for the warning/problem before the value is moved
        // into the shape conversion below — `RawFamily` may not even parse,
        // so this can't just read `family.id`.
        let id_hint = family_value
            .get("id")
            .and_then(|v| v.as_str())
            .unwrap_or("<unknown>")
            .to_string();
        let family: RawFamily = match serde_json::from_value(family_value) {
            Ok(family) => family,
            Err(e) => {
                let problem = Problem {
                    action_id: id_hint,
                    kind: ProblemKind::FamilyMalformed,
                    message: format!("a families[] entry doesn't match the expected shape: {e}"),
                };
                eprintln!(
                    "hyprnux-hyprland-settings: {}: {}, dropped",
                    source_path.display(),
                    problem.message
                );
                problems.push(problem);
                continue;
            }
        };
        match parse_family(family) {
            Ok(family) => {
                // The same-file half of a family id's uniqueness: the
                // part checkable inside this one file alone (an action id
                // of the very same source, or another family already kept
                // from it) — the cross-source half stays
                // `checker::check_family_ids`-only.
                let duplicate = actions.iter().any(|a| a.id == family.id)
                    || families.iter().any(|f| f.id == family.id);
                if duplicate {
                    let problem = Problem {
                        action_id: family.id.clone(),
                        kind: ProblemKind::DuplicateFamilyId,
                        message: format!(
                            "family {:?} repeats another family's or action's id in the \
                             same file",
                            family.id
                        ),
                    };
                    eprintln!(
                        "hyprnux-hyprland-settings: {}: {}, dropped",
                        source_path.display(),
                        problem.message
                    );
                    problems.push(problem);
                    continue;
                }
                families.push(family);
            }
            Err(problem) => {
                eprintln!(
                    "hyprnux-hyprland-settings: {}: {}, dropped",
                    source_path.display(),
                    problem.message
                );
                problems.push(problem);
            }
        }
    }
    Ok((
        Catalog {
            source: raw.source,
            actions,
            families,
        },
        problems,
    ))
}

/// Structural validation of one `families[]` entry (the
/// rules a single family can be checked against on
/// its own, without seeing the rest of the catalog or any other loaded
/// source). That no member combo is reused elsewhere, and the
/// cross-*source* half of a family id's uniqueness (a family id equalling
/// another *source*'s own) need that wider view, so they're
/// `check-shortcuts`-only, in `checker.rs`; the same-file half (this
/// family's id repeating an action's, or another family's, from the very
/// same file) is [`parse_catalog`]'s own job, right after this returns,
/// since both `actions` and every earlier family are already in hand
/// there. `Err` carries the same [`Problem`] shape [`parse_catalog`]
/// already uses for a dropped action, so a bad family is dropped (with a
/// stderr warning) the exact same way.
fn parse_family(family: RawFamily) -> Result<Family, Problem> {
    let problem = |kind: ProblemKind, message: String| Problem {
        action_id: family.id.clone(),
        kind,
        message,
    };
    if family.editable {
        return Err(problem(
            ProblemKind::FamilyNotEditable,
            format!(
                "family {:?} declares \"editable\": true, which isn't supported yet",
                family.id
            ),
        ));
    }
    if family.description.matches("{n}").count() != 1 {
        return Err(problem(
            ProblemKind::FamilyBadTemplate,
            format!(
                "family {:?}'s description {:?} must contain exactly one \"{{n}}\"",
                family.id, family.description
            ),
        ));
    }
    if family.members.len() < 2 {
        return Err(problem(
            ProblemKind::FamilyTooFewMembers,
            format!(
                "family {:?} has {} member(s), needs at least 2",
                family.id,
                family.members.len()
            ),
        ));
    }
    let mut seen_n = HashSet::new();
    let mut members = Vec::with_capacity(family.members.len());
    let mut modmask: Option<u32> = None;
    for member in family.members {
        if !seen_n.insert(member.n) {
            return Err(problem(
                ProblemKind::FamilyDuplicateMember,
                format!(
                    "family {:?} has more than one member with n = {}",
                    family.id, member.n
                ),
            ));
        }
        let combo = match Combo::parse(&member.combo) {
            Ok(combo) => combo,
            Err(_) => {
                return Err(problem(
                    ProblemKind::FamilyInvalidCombo,
                    format!(
                        "family {:?}'s member n = {} combo {:?} doesn't parse",
                        family.id, member.n, member.combo
                    ),
                ))
            }
        };
        match modmask {
            None => modmask = Some(combo.modmask),
            Some(expected) if expected == combo.modmask => {}
            Some(_) => {
                return Err(problem(
                    ProblemKind::FamilyMixedModifiers,
                    format!(
                        "family {:?}'s members don't all share the same modifiers \
                         (member n = {} is {:?})",
                        family.id, member.n, member.combo
                    ),
                ))
            }
        }
        members.push(FamilyMember {
            n: member.n,
            combo: member.combo,
        });
    }
    // Sorted once, here, at load time — every reader (`rows::reconcile`'s
    // own family-row loop, `rows::claim_family_members`) needs `members` in
    // `n` order and used to re-sort on every call; declaration order (an
    // author may list n=10 before n=1) is never meaningful past this point.
    members.sort_by_key(|member| member.n);
    Ok(Family {
        id: family.id,
        description: family.description,
        label: family.label,
        members,
    })
}

/// `$XDG_CONFIG_HOME/hyprnux/shortcuts.d` (falling back to
/// `$HOME/.config/…`), the one root a package can't ship — a user's own
/// hand-written catalog, if they ever add one. Through
/// [`crate::xdg::user_config_dir`].
/// `None` with no home folder known.
pub fn user_shortcuts_dir() -> Option<PathBuf> {
    crate::xdg::user_config_dir("shortcuts.d")
}

/// Discovery roots, priority order: `/usr/share/hyprnux/shortcuts.d`, then
/// the user's own — the order Settings' `manifest::loader::discovery_paths`
/// uses for `settings.d`, without its dev tier.
pub fn paths() -> Vec<PathBuf> {
    tiered_paths().into_iter().map(|(path, _)| path).collect()
}

/// [`paths`], each root tagged with its [`Tier`].
pub fn tiered_paths() -> Vec<TieredRoot> {
    let mut roots = Vec::new();
    roots.push((
        PathBuf::from("/usr/share/hyprnux/shortcuts.d"),
        Tier::System,
    ));
    roots.extend(user_shortcuts_dir().map(|dir| (dir, Tier::User)));
    roots
}

/// Loads every `*.json` catalog under `roots`, recursively, deduplicated by
/// `source` (first found wins). Invalid files are skipped with a warning
/// on stderr, same as `manifest::loader::load_manifests`.
pub fn discover(roots: &[PathBuf]) -> Catalogs {
    let mut found = Vec::new();
    for root in roots {
        if root.is_dir() {
            let mut visited = Visited::from_root(root);
            walk(root, &mut visited, &mut found);
        }
    }
    let mut seen = HashSet::new();
    let sources = found
        .into_iter()
        .filter(|catalog: &Catalog| seen.insert(catalog.source.clone()))
        .collect();
    Catalogs { sources }
}

/// Every folder is entered once per root ([`Visited`]): a folder symlink is
/// followed, but a symlink loop ends where it comes back to a folder
/// already walked.
fn walk(dir: &Path, visited: &mut Visited, found: &mut Vec<Catalog>) {
    for path in crate::files::sorted_entries(dir) {
        if path.is_dir() {
            // Same skip as `manifest::loader::walk`: a package's own
            // `locales/` folder lives next to its `shortcuts.d` catalogs
            // (or, here, could in principle sit under a `shortcuts.d` tree
            // too) and holds translation files, never catalogs — walking
            // into it would try to parse every `*.json` there as one.
            if path.file_name().and_then(|n| n.to_str()) != Some(crate::files::LOCALES_DIR)
                && visited.first_visit(&path)
            {
                walk(&path, visited, found);
            }
        } else if path.extension().and_then(|s| s.to_str()) == Some("json") {
            match std::fs::read_to_string(&path).map_err(|e| e.to_string()) {
                Ok(text) => match parse_catalog(&path, &text) {
                    Ok((catalog, _problems)) => found.push(catalog),
                    Err(e) => eprintln!(
                        "hyprnux-hyprland-settings: skipping invalid catalog {}: {e}",
                        path.display()
                    ),
                },
                Err(e) => eprintln!(
                    "hyprnux-hyprland-settings: skipping unreadable catalog {}: {e}",
                    path.display()
                ),
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The shell's catalog, which is another package's: `None` (said on
    /// stderr) when the shell is not in this repository.
    fn shell_catalog_path() -> Option<PathBuf> {
        // hyprnux-inputs: packages/hyprnux-shell/shortcuts.d/hyprnux-shell.json
        crate::testing::package_path("hyprnux-shell", "shortcuts.d/hyprnux-shell.json")
    }

    #[test]
    fn the_shell_s_real_catalog_loads() {
        let Some(path) = shell_catalog_path() else {
            return;
        };
        let text = std::fs::read_to_string(path).expect("the shell catalog exists");
        let (catalog, problems) = parse_catalog(Path::new("hyprnux-shell.json"), &text).unwrap();
        assert!(problems.is_empty(), "{problems:?}");
        assert_eq!(catalog.source, "hyprnux-shell");
        let tap = catalog
            .actions
            .iter()
            .find(|a| a.id == "launcherTap")
            .unwrap();
        assert!(tap.is_modifier_tap);
        assert!(
            tap.is_pre_bound(),
            "the launcher tap is still one of the shell's default shortcuts"
        );
        let toggle = catalog
            .actions
            .iter()
            .find(|a| a.id == "controlCenterToggle")
            .unwrap();
        assert!(toggle.is_pre_bound());
        assert_eq!(
            toggle.description.as_deref(),
            Some("Shell: Toggle control center")
        );
    }

    #[test]
    fn a_modifier_tap_is_never_offered_in_the_add_picker() {
        let Some(path) = shell_catalog_path() else {
            return;
        };
        let text = std::fs::read_to_string(path).expect("the shell catalog exists");
        let (catalog, _problems) = parse_catalog(Path::new("hyprnux-shell.json"), &text).unwrap();
        let catalogs = Catalogs {
            sources: vec![catalog],
        };
        assert!(!catalogs.pickable().any(|(_, a)| a.id == "launcherTap"));
        assert!(catalogs
            .pickable()
            .any(|(_, a)| a.id == "controlCenterToggle"));
    }

    /// This package's own catalog, `shortcuts.d/` of the folder above this
    /// crate.
    fn configs_catalog_path() -> PathBuf {
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../shortcuts.d/hyprnux-configs.json")
    }

    /// The Hyprnux base's own catalog is the one Settings lists (D39): it
    /// replaced this crate's old pick-only `hyprland.json`, and every action
    /// that catalog offered is still there under the same id.
    #[test]
    fn the_hyprnux_configs_catalog_loads_and_keeps_the_old_hyprland_ids() {
        let path = configs_catalog_path();
        let text = std::fs::read_to_string(&path).expect("the hyprnux-configs catalog exists");
        let (catalog, problems) = parse_catalog(&path, &text).unwrap();
        assert!(problems.is_empty(), "{problems:?}");
        assert_eq!(catalog.source, "hyprnux-configs");
        for id in [
            "windowClose",
            "windowFloat",
            "windowFullscreen",
            "windowMaximize",
            "windowPin",
            "windowCenter",
            "focusLeft",
            "focusRight",
            "focusUp",
            "focusDown",
            "workspaceNext",
            "workspacePrevious",
            "moveToNextWorkspace",
            "moveToPreviousWorkspace",
        ] {
            assert!(
                catalog.actions.iter().any(|a| a.id == id),
                "missing action {id}"
            );
        }
        assert!(
            catalog
                .actions
                .iter()
                .any(|a| a.dispatch == Dispatch::App("terminal".to_string())),
            "the app roles are listed"
        );
    }

    #[test]
    fn dedup_by_source_keeps_the_first_found() {
        let a = crate::testing::test_dir("shortcuts-a");
        let b = crate::testing::test_dir("shortcuts-b");
        std::fs::write(
            a.path().join("one.json"),
            r#"{"source": "dup", "actions": [{"id": "x", "label": "X", "global": "a"}]}"#,
        )
        .unwrap();
        std::fs::write(
            b.path().join("one.json"),
            r#"{"source": "dup", "actions": [{"id": "y", "label": "Y", "global": "b"}]}"#,
        )
        .unwrap();
        let catalogs = discover(&[a.path().to_path_buf(), b.path().to_path_buf()]);
        assert_eq!(catalogs.sources.len(), 1);
        assert_eq!(catalogs.sources[0].actions[0].id, "x");
    }

    #[test]
    fn an_unknown_dispatch_fn_is_dropped_but_the_rest_of_the_catalog_loads() {
        let text = r#"{"source": "s", "actions": [
            {"id": "ok", "label": "OK", "global": "g"},
            {"id": "bad", "label": "Bad", "dispatch": {"fn": "totally_unknown_thing"}}
        ]}"#;
        let (catalog, problems) = parse_catalog(Path::new("t.json"), text).unwrap();
        assert_eq!(catalog.actions.len(), 1);
        assert_eq!(catalog.actions[0].id, "ok");
        assert_eq!(problems.len(), 1);
        assert_eq!(problems[0].kind, ProblemKind::UnknownDispatchFn);
        assert_eq!(problems[0].action_id, "bad");
    }

    #[test]
    fn global_and_dispatch_together_is_rejected() {
        let text = r#"{"source": "s", "actions": [
            {"id": "bad", "label": "Bad", "global": "g", "dispatch": {"fn": "focus"}}
        ]}"#;
        let (catalog, problems) = parse_catalog(Path::new("t.json"), text).unwrap();
        assert!(catalog.actions.is_empty());
        assert_eq!(problems.len(), 1);
        assert_eq!(problems[0].kind, ProblemKind::DispatchArity);
    }

    #[test]
    fn neither_global_nor_dispatch_is_rejected() {
        let text = r#"{"source": "s", "actions": [{"id": "bad", "label": "Bad"}]}"#;
        let (catalog, problems) = parse_catalog(Path::new("t.json"), text).unwrap();
        assert!(catalog.actions.is_empty());
        assert_eq!(problems.len(), 1);
        assert_eq!(problems[0].kind, ProblemKind::DispatchArity);
    }

    #[test]
    fn dotted_dispatch_fns_are_allowed() {
        assert!(is_allowed_fn("window.close"));
        assert!(is_allowed_fn("workspace.change"));
        assert!(is_allowed_fn("focus"));
        assert!(is_allowed_fn("exec_cmd"));
        assert!(!is_allowed_fn("os.exec"));
        assert!(!is_allowed_fn("totally_unknown_thing"));
    }

    /// A prefix-matching `dispatch.fn` whose suffix isn't a bare identifier
    /// must be rejected exactly like an unknown one — this is what stops a
    /// hostile (or just malformed) catalog action from being spliced
    /// unquoted into generated Lua as `hl.dsp.<fn>(...)`
    /// (`generate.rs::dispatch_lua`).
    #[test]
    fn a_prefix_matching_but_non_identifier_suffix_is_rejected() {
        assert!(!is_allowed_fn("window."));
        assert!(!is_allowed_fn("window.close() end os.execute(\"x\") --"));
        assert!(!is_allowed_fn("window.close(\"x\")"));
        assert!(!is_allowed_fn("window.a.b"));
        assert!(!is_allowed_fn("window.a b"));
        assert!(!is_allowed_fn("window.\"x\""));
    }

    /// The same hostile suffix, on an actual catalog action, is dropped at
    /// load time (with a warning) the same way `totally_unknown_thing` is —
    /// the rest of the catalog still loads.
    #[test]
    fn a_hostile_dispatch_fn_is_dropped_but_the_rest_of_the_catalog_loads() {
        let text = r#"{"source": "s", "actions": [
            {"id": "ok", "label": "OK", "global": "g"},
            {"id": "bad", "label": "Bad", "dispatch": {"fn": "window.close() end os.execute(\"x\") --"}}
        ]}"#;
        let (catalog, _problems) = parse_catalog(Path::new("t.json"), text).unwrap();
        assert_eq!(catalog.actions.len(), 1);
        assert_eq!(catalog.actions[0].id, "ok");
    }

    /// Valid flags are kept, in the catalog's own declared order.
    #[test]
    fn valid_flags_are_kept_in_declared_order() {
        let text = r#"{"source": "s", "actions": [
            {"id": "volumeUp", "label": "Up", "global": "g",
             "flags": ["locked", "repeating"]}
        ]}"#;
        let (catalog, problems) = parse_catalog(Path::new("t.json"), text).unwrap();
        assert!(problems.is_empty(), "{problems:?}");
        assert_eq!(catalog.actions[0].flags, vec!["locked", "repeating"]);
    }

    #[test]
    fn an_unknown_flag_drops_the_action() {
        let text = r#"{"source": "s", "actions": [
            {"id": "ok", "label": "OK", "global": "g"},
            {"id": "bad", "label": "Bad", "global": "g", "flags": ["not_a_real_flag"]}
        ]}"#;
        let (catalog, problems) = parse_catalog(Path::new("t.json"), text).unwrap();
        assert_eq!(catalog.actions.len(), 1);
        assert_eq!(catalog.actions[0].id, "ok");
        assert_eq!(problems.len(), 1);
        assert_eq!(problems[0].kind, ProblemKind::UnknownFlag);
        assert_eq!(problems[0].action_id, "bad");
    }

    #[test]
    fn a_duplicate_flag_drops_the_action() {
        let text = r#"{"source": "s", "actions": [
            {"id": "bad", "label": "Bad", "global": "g", "flags": ["locked", "locked"]}
        ]}"#;
        let (catalog, problems) = parse_catalog(Path::new("t.json"), text).unwrap();
        assert!(catalog.actions.is_empty());
        assert_eq!(problems.len(), 1);
        assert_eq!(problems[0].kind, ProblemKind::DuplicateFlag);
    }

    /// Every flag Hyprland v0.56.2's `bind()` reads
    /// (`LuaBindingsToplevel.cpp:188-249` @efb5099), `auto_consuming`
    /// included even though the stub omits it.
    #[test]
    fn every_hyprland_flag_is_allowed() {
        for flag in ALLOWED_FLAGS {
            assert!(invalid_flags("a", &[flag.to_string()]).is_none(), "{flag}");
        }
        assert!(ALLOWED_FLAGS.contains(&"auto_consuming"));
    }

    /// An `app` kind parses into `Dispatch::App`, is pickable,
    /// and — with `description`+`defaults` — pre-bound, so it gets a
    /// "Hyprnux" row (the base binds it through `hyprnux.lib.apps`).
    #[test]
    fn an_app_action_parses_and_is_pickable_and_pre_bound() {
        let text = r#"{"source": "s", "actions": [
            {"id": "terminal", "label": "Terminal", "app": "terminal",
             "description": "App: Terminal", "defaults": ["SUPER + Return"]}
        ]}"#;
        let (catalog, problems) = parse_catalog(Path::new("t.json"), text).unwrap();
        assert!(problems.is_empty(), "{problems:?}");
        assert_eq!(catalog.actions.len(), 1);
        let action = &catalog.actions[0];
        assert_eq!(action.dispatch, Dispatch::App("terminal".to_string()));
        assert!(action.is_pre_bound());
        let catalogs = Catalogs {
            sources: vec![catalog],
        };
        assert!(catalogs.pickable().any(|(_, a)| a.id == "terminal"));
        assert!(catalogs.pre_bound().any(|(_, a)| a.id == "terminal"));
    }

    #[test]
    fn an_unknown_app_role_drops_the_action() {
        let text = r#"{"source": "s", "actions": [
            {"id": "bad", "label": "Bad", "app": "not_a_real_role"}
        ]}"#;
        let (catalog, problems) = parse_catalog(Path::new("t.json"), text).unwrap();
        assert!(catalog.actions.is_empty());
        assert_eq!(problems.len(), 1);
        assert_eq!(problems[0].kind, ProblemKind::UnknownAppRole);
    }

    #[test]
    fn app_together_with_global_is_rejected() {
        let text = r#"{"source": "s", "actions": [
            {"id": "bad", "label": "Bad", "app": "terminal", "global": "g"}
        ]}"#;
        let (catalog, problems) = parse_catalog(Path::new("t.json"), text).unwrap();
        assert!(catalog.actions.is_empty());
        assert_eq!(problems.len(), 1);
        assert_eq!(problems[0].kind, ProblemKind::DispatchArity);
    }

    fn action_with(defaults: &[&str], description: Option<&str>, prebound: bool) -> CatalogAction {
        CatalogAction {
            id: "a".to_string(),
            label: "A".to_string(),
            dispatch: Dispatch::Global("g".to_string()),
            defaults: defaults.iter().map(|d| d.to_string()).collect(),
            description: description.map(str::to_string),
            is_modifier_tap: false,
            flags: Vec::new(),
            prebound,
        }
    }

    /// Pre-bound needs a description, and then either defaults or
    /// `prebound`.
    #[test]
    fn is_pre_bound_truth_table() {
        let keys: &[&str] = &["SUPER + A"];
        let none: &[&str] = &[];
        let cases = [
            (keys, Some("App: A"), false, true),
            (keys, Some("App: A"), true, true),
            (none, Some("App: A"), true, true),
            (none, Some("App: A"), false, false),
            (keys, None, false, false),
            (keys, None, true, false),
            (none, None, true, false),
            (none, None, false, false),
        ];
        for (defaults, description, prebound, expected) in cases {
            assert_eq!(
                action_with(defaults, description, prebound).is_pre_bound(),
                expected,
                "defaults {defaults:?}, description {description:?}, prebound {prebound}"
            );
        }
    }

    /// `"prebound": true` with no `defaults` loads as a pre-bound action
    /// (a "Hyprnux" row with no keys yet); without the flag the same action
    /// is pick-only.
    #[test]
    fn a_prebound_action_with_no_defaults_is_pre_bound() {
        let text = r#"{"source": "s", "actions": [
            {"id": "ws", "label": "WS", "global": "g", "prebound": true,
             "description": "Workspace: Show or hide Notes", "defaults": []},
            {"id": "pick", "label": "Pick", "global": "g",
             "description": "Workspace: Pick only"}
        ]}"#;
        let (catalog, problems) = parse_catalog(Path::new("t.json"), text).unwrap();
        assert!(problems.is_empty(), "{problems:?}");
        assert!(catalog.actions[0].prebound);
        assert!(!catalog.actions[1].prebound, "absent means false");
        let catalogs = Catalogs {
            sources: vec![catalog],
        };
        let pre_bound: Vec<&str> = catalogs.pre_bound().map(|(_, a)| a.id.as_str()).collect();
        assert_eq!(pre_bound, vec!["ws"]);
        assert!(catalogs.pickable().any(|(_, a)| a.id == "ws"));
    }

    #[test]
    fn prebound_without_a_description_drops_the_action() {
        let text = r#"{"source": "s", "actions": [
            {"id": "ok", "label": "OK", "global": "g"},
            {"id": "bad", "label": "Bad", "global": "g", "prebound": true}
        ]}"#;
        let (catalog, problems) = parse_catalog(Path::new("t.json"), text).unwrap();
        assert_eq!(catalog.actions.len(), 1);
        assert_eq!(catalog.actions[0].id, "ok");
        assert_eq!(problems.len(), 1);
        assert_eq!(problems[0].kind, ProblemKind::PreboundWithoutDescription);
        assert_eq!(problems[0].action_id, "bad");
    }

    #[test]
    fn prebound_with_a_kind_drops_the_action() {
        let text = r#"{"source": "s", "actions": [
            {"id": "tap", "label": "Tap", "global": "g", "kind": "modifierTap",
             "prebound": true, "description": "Shell: Tap"}
        ]}"#;
        let (catalog, problems) = parse_catalog(Path::new("t.json"), text).unwrap();
        assert!(catalog.actions.is_empty());
        assert_eq!(problems.len(), 1);
        assert_eq!(problems[0].kind, ProblemKind::PreboundWithKind);
        assert_eq!(problems[0].action_id, "tap");
    }

    /// `discover` (the app's own loader, via [`walk`]) must skip a
    /// `locales/` folder exactly like `manifest::loader::walk` does — a
    /// well-formed catalog planted in there proves it's actually skipped
    /// (rather than merely dropped for being invalid JSON, which would mask
    /// the bug): if `walk` didn't skip it, this would show up as a second,
    /// spurious source.
    #[test]
    fn discover_skips_a_locales_folder_next_to_a_catalog() {
        let dir = crate::testing::test_dir("shortcuts-skip-locales");
        std::fs::write(
            dir.path().join("a.json"),
            r#"{"source": "a", "actions": [{"id": "x", "label": "X", "global": "g"}]}"#,
        )
        .unwrap();
        let locales = dir.path().join("locales");
        std::fs::create_dir_all(&locales).unwrap();
        std::fs::write(
            locales.join("en.json"),
            r#"{"source": "leaked-from-locales", "actions": []}"#,
        )
        .unwrap();
        let catalogs = discover(&[dir.path().to_path_buf()]);
        assert_eq!(catalogs.sources.len(), 1, "{catalogs:?}");
        assert_eq!(catalogs.sources[0].source, "a");
    }

    /// A folder linking back to the root is a loop the walk enters once:
    /// each catalog loads once, not once per lap until the path is too long.
    #[test]
    fn a_symlink_loop_under_a_root_is_walked_once() {
        let root = crate::testing::test_dir("shortcuts-symlink-loop");
        let package = root.path().join("acme");
        std::fs::create_dir_all(&package).unwrap();
        std::fs::write(
            package.join("a.json"),
            r#"{"source": "a", "actions": [{"id": "x", "label": "X", "global": "g"}]}"#,
        )
        .unwrap();
        std::os::unix::fs::symlink("..", package.join("loop")).unwrap();

        let catalogs = discover(&[root.path().to_path_buf()]);
        assert_eq!(catalogs.sources.len(), 1, "{catalogs:?}");
        assert_eq!(catalogs.sources[0].source, "a");
    }

    // -- `families[]` --

    fn family_json(members: &str) -> String {
        format!(
            r#"{{"source": "s", "families": [
                {{"id": "workspaceFocus", "label": "$L",
                  "description": "Workspace: Go to workspace {{n}}",
                  "members": [{members}]}}
            ]}}"#
        )
    }

    #[test]
    fn a_valid_family_parses() {
        let text = family_json(
            r#"{"n": 1, "combo": "SUPER + 1"}, {"n": 2, "combo": "SUPER + 2"},
               {"n": 10, "combo": "SUPER + 0"}"#,
        );
        let (catalog, problems) = parse_catalog(Path::new("t.json"), &text).unwrap();
        assert!(problems.is_empty(), "{problems:?}");
        assert_eq!(catalog.families.len(), 1);
        let family = &catalog.families[0];
        assert_eq!(family.id, "workspaceFocus");
        assert_eq!(family.members.len(), 3);
        assert_eq!(family.members[0].n, 1);
        assert_eq!(family.members[0].combo, "SUPER + 1");
    }

    #[test]
    fn editable_true_is_refused() {
        let text = r#"{"source": "s", "families": [
            {"id": "workspaceFocus", "label": "$L",
             "description": "Workspace: Go to workspace {n}", "editable": true,
             "members": [{"n": 1, "combo": "SUPER + 1"}, {"n": 2, "combo": "SUPER + 2"}]}
        ]}"#;
        let (catalog, problems) = parse_catalog(Path::new("t.json"), text).unwrap();
        assert!(catalog.families.is_empty());
        assert_eq!(problems.len(), 1);
        assert_eq!(problems[0].kind, ProblemKind::FamilyNotEditable);
    }

    #[test]
    fn a_description_with_no_n_placeholder_is_rejected() {
        let text = family_json_with_description(
            "Workspace: Go to a workspace",
            r#"{"n": 1, "combo": "SUPER + 1"}, {"n": 2, "combo": "SUPER + 2"}"#,
        );
        let (catalog, problems) = parse_catalog(Path::new("t.json"), &text).unwrap();
        assert!(catalog.families.is_empty());
        assert_eq!(problems[0].kind, ProblemKind::FamilyBadTemplate);
    }

    #[test]
    fn a_description_with_two_n_placeholders_is_rejected() {
        let text = family_json_with_description(
            "Workspace: Go to workspace {n} (was {n})",
            r#"{"n": 1, "combo": "SUPER + 1"}, {"n": 2, "combo": "SUPER + 2"}"#,
        );
        let (catalog, problems) = parse_catalog(Path::new("t.json"), &text).unwrap();
        assert!(catalog.families.is_empty());
        assert_eq!(problems[0].kind, ProblemKind::FamilyBadTemplate);
    }

    fn family_json_with_description(description: &str, members: &str) -> String {
        format!(
            r#"{{"source": "s", "families": [
                {{"id": "workspaceFocus", "label": "$L", "description": {description:?},
                  "members": [{members}]}}
            ]}}"#
        )
    }

    #[test]
    fn fewer_than_two_members_is_rejected() {
        let text = family_json(r#"{"n": 1, "combo": "SUPER + 1"}"#);
        let (catalog, problems) = parse_catalog(Path::new("t.json"), &text).unwrap();
        assert!(catalog.families.is_empty());
        assert_eq!(problems[0].kind, ProblemKind::FamilyTooFewMembers);
    }

    #[test]
    fn a_duplicate_n_is_rejected() {
        let text =
            family_json(r#"{"n": 1, "combo": "SUPER + 1"}, {"n": 1, "combo": "SUPER + ALT + 1"}"#);
        let (catalog, problems) = parse_catalog(Path::new("t.json"), &text).unwrap();
        assert!(catalog.families.is_empty());
        assert_eq!(problems[0].kind, ProblemKind::FamilyDuplicateMember);
    }

    #[test]
    fn mixed_modifiers_across_members_is_rejected() {
        let text =
            family_json(r#"{"n": 1, "combo": "SUPER + 1"}, {"n": 2, "combo": "SUPER + ALT + 2"}"#);
        let (catalog, problems) = parse_catalog(Path::new("t.json"), &text).unwrap();
        assert!(catalog.families.is_empty());
        assert_eq!(problems[0].kind, ProblemKind::FamilyMixedModifiers);
    }

    #[test]
    fn a_member_combo_that_does_not_parse_is_rejected() {
        let text = family_json(r#"{"n": 1, "combo": "SUPER +"}, {"n": 2, "combo": "SUPER + 2"}"#);
        let (catalog, problems) = parse_catalog(Path::new("t.json"), &text).unwrap();
        assert!(catalog.families.is_empty());
        assert_eq!(problems[0].kind, ProblemKind::FamilyInvalidCombo);
    }

    /// A bad family is dropped, with a stderr warning — the rest of the
    /// catalog (its own actions, and any other family) still loads.
    #[test]
    fn a_bad_family_is_dropped_but_the_rest_of_the_catalog_loads() {
        let text = r#"{"source": "s", "actions": [
            {"id": "ok", "label": "OK", "global": "g"}
        ], "families": [
            {"id": "bad", "label": "$L", "description": "Workspace: no placeholder",
             "members": [{"n": 1, "combo": "SUPER + 1"}, {"n": 2, "combo": "SUPER + 2"}]},
            {"id": "good", "label": "$L", "description": "Workspace: Go to workspace {n}",
             "members": [{"n": 1, "combo": "SUPER + 1"}, {"n": 2, "combo": "SUPER + 2"}]}
        ]}"#;
        let (catalog, problems) = parse_catalog(Path::new("t.json"), text).unwrap();
        assert_eq!(catalog.actions.len(), 1);
        assert_eq!(catalog.families.len(), 1);
        assert_eq!(catalog.families[0].id, "good");
        assert_eq!(problems.len(), 1);
        assert_eq!(problems[0].kind, ProblemKind::FamilyBadTemplate);
    }

    /// Review fix: two families sharing an id in the very same file — the
    /// same-file half of a family id's uniqueness — is caught in-app, not
    /// only by `check-shortcuts`: the first loads, the second is dropped
    /// (with the rest of the catalog still loading), so two rows never end
    /// up with the same `fam:` id.
    #[test]
    fn a_second_family_repeating_an_earlier_family_s_id_in_the_same_file_is_dropped() {
        let text = r#"{"source": "s", "families": [
            {"id": "dup", "label": "$L", "description": "Workspace: Go to workspace {n}",
             "members": [{"n": 1, "combo": "SUPER + 1"}, {"n": 2, "combo": "SUPER + 2"}]},
            {"id": "dup", "label": "$L", "description": "Workspace: Send to workspace {n}",
             "members": [{"n": 1, "combo": "SUPER + SHIFT + 1"},
                         {"n": 2, "combo": "SUPER + SHIFT + 2"}]}
        ]}"#;
        let (catalog, problems) = parse_catalog(Path::new("t.json"), text).unwrap();
        assert_eq!(catalog.families.len(), 1);
        assert_eq!(
            catalog.families[0].description, "Workspace: Go to workspace {n}",
            "the first one kept, same as duplicate action ids"
        );
        assert_eq!(problems.len(), 1);
        assert_eq!(problems[0].kind, ProblemKind::DuplicateFamilyId);
    }

    /// Same rule, against an action id of the very same file.
    #[test]
    fn a_family_id_equal_to_an_action_id_in_the_same_file_is_dropped() {
        let text = r#"{"source": "s", "actions": [
            {"id": "dup", "label": "OK", "global": "g"}
        ], "families": [
            {"id": "dup", "label": "$L", "description": "Workspace: Go to workspace {n}",
             "members": [{"n": 1, "combo": "SUPER + 1"}, {"n": 2, "combo": "SUPER + 2"}]}
        ]}"#;
        let (catalog, problems) = parse_catalog(Path::new("t.json"), text).unwrap();
        assert_eq!(catalog.actions.len(), 1);
        assert!(catalog.families.is_empty());
        assert_eq!(problems.len(), 1);
        assert_eq!(problems[0].kind, ProblemKind::DuplicateFamilyId);
    }

    /// Review fix: a `families[]` entry that doesn't even match the
    /// expected shape (here, a member missing its `combo`) is dropped on
    /// its own — the whole file, its `actions` included, still loads,
    /// rather than `serde_json::from_str::<RawCatalog>` failing outright.
    #[test]
    fn a_malformed_family_entry_is_dropped_but_the_rest_of_the_catalog_loads() {
        let text = r#"{"source": "s", "actions": [
            {"id": "ok", "label": "OK", "global": "g"}
        ], "families": [
            {"id": "bad", "label": "$L", "description": "Workspace: Go to workspace {n}",
             "members": [{"n": 1}]}
        ]}"#;
        let (catalog, problems) = parse_catalog(Path::new("t.json"), text).unwrap();
        assert_eq!(catalog.actions.len(), 1, "{problems:?}");
        assert!(catalog.families.is_empty());
        assert_eq!(problems.len(), 1);
        assert_eq!(problems[0].kind, ProblemKind::FamilyMalformed);
        assert_eq!(
            problems[0].action_id, "bad",
            "the id hint, read before conversion"
        );
    }

    #[test]
    fn catalogs_families_iterates_every_source_s_families() {
        let (catalog, problems) = parse_catalog(
            Path::new("t.json"),
            &family_json(r#"{"n": 1, "combo": "SUPER + 1"}, {"n": 2, "combo": "SUPER + 2"}"#),
        )
        .unwrap();
        assert!(problems.is_empty(), "{problems:?}");
        let catalogs = Catalogs {
            sources: vec![catalog],
        };
        let found: Vec<&str> = catalogs.families().map(|(_, f)| f.id.as_str()).collect();
        assert_eq!(found, vec!["workspaceFocus"]);
    }

    // -- The cases offered to hyprnux-configs (docs/shortcuts-catalog-vectors.json) --

    /// Where a vector's `refused` puts [`parse_catalog`]'s first problem,
    /// inside the action, for each kind an action is dropped for.
    fn refused_field(kind: ProblemKind) -> &'static str {
        match kind {
            ProblemKind::DispatchArity => "dispatch",
            ProblemKind::UnknownDispatchFn => "dispatch.fn",
            ProblemKind::UnknownAppRole => "app",
            ProblemKind::UnknownFlag | ProblemKind::DuplicateFlag => "flags",
            ProblemKind::PreboundWithoutDescription => "description",
            ProblemKind::PreboundWithKind => "kind",
            other => panic!("{other:?} is a family's problem, never an action's"),
        }
    }

    /// The field a "missing field" shape error names.
    fn missing_field(error: &str) -> Option<&str> {
        let (_, rest) = error.split_once("missing field `")?;
        rest.split_once('`').map(|(name, _)| name)
    }

    /// `action` without the field at the dotted `path`.
    fn without(action: &serde_json::Value, path: &str) -> serde_json::Value {
        let mut action = action.clone();
        let (parents, last) = match path.rsplit_once('.') {
            Some((parents, last)) => (Some(parents), last),
            None => (None, path),
        };
        let mut at = &mut action;
        for segment in parents.into_iter().flat_map(|parents| parents.split('.')) {
            at = at
                .get_mut(segment)
                .unwrap_or_else(|| panic!("no {segment:?} on the way to {path:?}"));
        }
        at.as_object_mut().expect("an object").remove(last);
        action
    }

    /// Every case of `docs/shortcuts-catalog-vectors.json` (offered to
    /// hyprnux-configs' gen-catalog, not wired yet): an accepted action loads with no
    /// problem (pre-bound when it says `"prebound": true`); a refused one
    /// doesn't load, its first problem at `refused`: a problem
    /// [`parse_catalog`] reports, else a shape the whole file is refused
    /// for (a missing field the error names, or a field the file loads
    /// without). `fields` lists the action's fields and the one it is
    /// refused for. Every problem an action can have has a case.
    #[test]
    fn the_shared_catalog_vectors_hold() {
        let path =
            Path::new(env!("CARGO_MANIFEST_DIR")).join("../docs/shortcuts-catalog-vectors.json");
        let text = std::fs::read_to_string(&path).expect("the vectors exist");
        let file: serde_json::Value = serde_json::from_str(&text).expect("valid JSON");
        assert!(file["about"]
            .as_str()
            .is_some_and(|about| !about.is_empty()));
        let vectors = file["vectors"].as_array().expect("a vectors list");
        let parse = |action: &serde_json::Value| {
            let text = serde_json::json!({ "source": "vectors", "actions": [action] }).to_string();
            parse_catalog(Path::new("vectors.json"), &text)
        };
        let mut names = HashSet::new();
        let mut kinds = Vec::new();
        for vector in vectors {
            let name = vector["name"].as_str().expect("a name");
            assert!(names.insert(name), "{name} twice");
            let action = &vector["action"];
            let accepted = vector["accepted"].as_bool().expect("accepted is a boolean");
            let refused = vector["refused"].as_str();
            assert_eq!(
                accepted,
                refused.is_none(),
                "{name}: refused iff not accepted"
            );

            let mut fields: Vec<&str> = action
                .as_object()
                .expect("an object")
                .keys()
                .map(String::as_str)
                .collect();
            fields.extend(refused.and_then(|path| path.split('.').next()));
            fields.sort_unstable();
            fields.dedup();
            let listed: Vec<&str> = vector["fields"]
                .as_array()
                .expect("a fields list")
                .iter()
                .map(|field| field.as_str().expect("a field name"))
                .collect();
            assert_eq!(listed, fields, "{name}: fields");

            match (parse(action), refused) {
                (Ok((catalog, problems)), None) => {
                    assert!(problems.is_empty(), "{name}: {problems:?}");
                    let ids: Vec<&str> = catalog.actions.iter().map(|a| a.id.as_str()).collect();
                    assert_eq!(ids, [action["id"].as_str().expect("an id")], "{name}");
                    if action["prebound"] == serde_json::Value::Bool(true) {
                        assert!(catalog.actions[0].is_pre_bound(), "{name}");
                    }
                }
                (Ok((catalog, problems)), Some(refused)) => {
                    assert!(catalog.actions.is_empty(), "{name}: still loaded");
                    let first = problems
                        .first()
                        .unwrap_or_else(|| panic!("{name}: no problem"));
                    assert_eq!(refused_field(first.kind), refused, "{name}: {first:?}");
                    kinds.push(first.kind);
                }
                (Err(error), Some(refused)) => match missing_field(&error) {
                    Some(missing) => {
                        assert_eq!(Some(missing), refused.rsplit('.').next(), "{name}: {error}")
                    }
                    None => assert!(
                        parse(&without(action, refused)).is_ok(),
                        "{name}: {error} isn't about {refused}"
                    ),
                },
                (Err(error), None) => panic!("{name}: refused: {error}"),
            }
        }
        for kind in [
            ProblemKind::DispatchArity,
            ProblemKind::UnknownDispatchFn,
            ProblemKind::UnknownAppRole,
            ProblemKind::UnknownFlag,
            ProblemKind::DuplicateFlag,
            ProblemKind::PreboundWithoutDescription,
            ProblemKind::PreboundWithKind,
        ] {
            assert!(kinds.contains(&kind), "no case for {kind:?}");
        }
    }
}
