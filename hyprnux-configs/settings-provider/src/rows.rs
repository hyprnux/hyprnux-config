//! Reconciliation: live binds + `keybinds.json` + catalogs →
//! the rows a page would show. Pure data, no rendering: [`Row`]'s
//! `title`/`subtitle` are [`LiveText`] (resolved by whichever page shows
//! them, in the UI language), and nothing here
//! knows about `live::list::LiveItem`, `itemToggle`, or any other
//! renderer-facing shape — that translation is `source.rs`'s job, not
//! this one's.

use std::collections::{BTreeMap, HashSet};

use super::catalog::{Catalogs, Family, FamilyMember};
use super::combo::Combo;
use super::generate;
use super::live_binds::LiveBind;
use super::model::{Action, KeybindsFile, Override, RemovedBind};
use crate::text::LiveText;

/// What [`reconcile`] needs of the loaded probe — kept local
/// rather than depending on the `Probe`/`Snapshot` types of
/// `KeybindsState`, since reconciliation only ever needs these two
/// values out of it.
#[derive(Debug, Clone, Copy, Default)]
pub struct ProbeInfo<'a> {
    /// `Some(generation)` when Hyprland reports `hyprnux_keybinds` as
    /// loaded; `None` when it's missing or the probe couldn't run.
    pub generation: Option<&'a str>,
    pub failed: &'a [String],
}

/// Which of the three kinds of row this is.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum RowKind {
    /// A catalog action a package pre-binds by default.
    Hyprnux {
        source: String,
        id: String,
        modifier_tap: bool,
    },
    /// A `binds[]` entry the user added.
    Yours { bind_id: String },
    /// A live bind Settings doesn't own — read-only apart from turning it
    /// off (a `disabled[]` entry, once turned off).
    Foreign,
    /// A `families[]` entry: a locked, read-only
    /// row standing in for every one of its members' live binds — no
    /// enable toggle, no editable keys, no drill-in (`editable: true`
    /// isn't supported yet, refused at load time).
    Family { source: String, id: String },
}

/// One row of the Shortcuts list (without any of the
/// `live::list` rendering shape — see the module doc).
#[derive(Debug, Clone, PartialEq)]
pub struct Row {
    pub id: String,
    pub kind: RowKind,
    pub title: LiveText,
    pub subtitle: Option<LiveText>,
    /// This row's combo(s), as Hyprland text — empty for an unknown key
    /// (a `code:` bind with nothing else claiming it), and for a `prebound`
    /// catalog action with no defaults until the user gives it keys.
    pub keys: Vec<String>,
    /// `None` for an unknown key (no switch is offered there either).
    pub enabled: Option<bool>,
    /// A conflicting combo is in play — shown as a
    /// trailing warning icon regardless of which subtitle is showing.
    pub warning: bool,
    /// The description's text before the first `": "`, trimmed and
    /// ASCII-lowercased — `None` when there's no such
    /// prefix. Feeds the `category` facet [`source::build_item`] puts on
    /// the row, and `check-shortcuts`' `invalid-category` rule.
    pub category: Option<String>,
    /// English text the search matcher also matches but never draws:
    /// every row's own raw/catalog description,
    /// plus (for a "yours" row) its kind word — so "media" finds a yours
    /// row bound to a media catalog action too.
    pub search_terms: Vec<String>,
    /// The canonical text of the combo this row conflicts on, set exactly
    /// when [`Self::warning`] is — feeds the
    /// `sharedCombo` facet so a row's ⚠ can key-search the conflict
    /// without the renderer knowing anything about keybinds.
    pub shared_combo: Option<String>,
    /// Turning this row off stops other shortcuts too: only an
    /// on foreign row, whose "turn off" unbinds its whole combo, while
    /// [`unclaimed_on_combo`] would record another bind there besides its
    /// own `(description, submap)`, or a bind on that combo in another
    /// submap the unbind reaches ([`LiveBind::reached_by_settings_unbind`]:
    /// `hl.unbind` removes the combo in every submap built before it). A
    /// Hyprnux or "yours" row's switch only ever stops itself.
    pub off_stops_others: bool,
}

/// The two lists a page shows: `main` (the page's own
/// section) and `other` (its Advanced "Shortcuts without a name" section).
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Rows {
    pub main: Vec<Row>,
    pub other: Vec<Row>,
}

/// Groups still-unclaimed live binds for [`reconcile`]'s foreign-row pass:
/// `(combo, submap, description)`, `combo` being `None` for a key still
/// unknown (a Lua `code:` bind Hyprland's two outputs didn't agree on —
/// those can only ever group with one another).
type ForeignGroupKey = (Option<(u32, String)>, String, String);

/// One row, still carrying the bookkeeping [`reconcile`] needs but a
/// caller never sees (its combo/submap/description, for conflict
/// detection and bucketing) — kept apart from the public [`Row`] so that
/// type stays a plain, page-agnostic display record.
struct Built {
    row: Row,
    combo: Option<Combo>,
    submap: String,
    non_consuming: bool,
    description: String,
    main: bool,
    /// Sort key for the `foreign` group only (by title, then by
    /// keys — Hyprnux/yours rows keep their catalog/file order instead).
    sort_key: (String, String),
    /// Whether [`mark_conflicts`] may overwrite this
    /// row's subtitle with the conflict text — `true` only for a "yours"
    /// row's own kind subtitle ("Opens an app"/"Runs a command"), which the
    /// conflict outranks; `false` (the existing rule) everywhere else,
    /// including once a higher-priority overlay (`rejected`/
    /// `missingAction`/`notTurnedOff`) already replaced it.
    replaceable_subtitle: bool,
}

/// The description's text before the first `": "`, trimmed and
/// ASCII-lowercased — `None` for an empty or absent
/// prefix.
pub(crate) fn category_from_description(description: &str) -> Option<String> {
    let idx = description.find(": ")?;
    let prefix = description[..idx].trim();
    (!prefix.is_empty()).then(|| prefix.to_ascii_lowercase())
}

/// A "yours" row's category: an app or a command sit in
/// their own fixed category; a catalog action's row uses that action's own
/// prefix, the same rule as a Hyprnux row.
fn yours_category(action: &Action, catalogs: &Catalogs) -> Option<String> {
    match action {
        Action::App { .. } => Some("app".to_string()),
        Action::Command { .. } => Some("utilities".to_string()),
        Action::Catalog { source, id } => catalogs
            .action(source, id)
            .and_then(|action| action.description.as_deref())
            .and_then(category_from_description),
    }
}

/// A "yours" row's search terms: the kind
/// word, plus — for a catalog action — that action's own English
/// description, so "media" finds a yours row bound to a media catalog
/// action even though its own title is whatever the user named it.
fn yours_search_terms(action: &Action, catalogs: &Catalogs) -> Vec<String> {
    match action {
        Action::App { .. } => vec!["app".to_string()],
        Action::Command { .. } => vec!["command".to_string()],
        Action::Catalog { source, id } => {
            let mut terms = vec!["action".to_string()];
            if let Some(description) = catalogs
                .action(source, id)
                .and_then(|action| action.description.clone())
            {
                terms.push(description);
            }
            terms
        }
    }
}

/// Which live binds a Hyprnux or "yours" row already accounts for:
/// `true` at index `i` means `live[i]` matches a
/// pre-bound catalog action's effective combo+description, a `binds[]`
/// entry's keys+name, or a family member (see [`compute_claims`]), and so
/// must never also become — or be captured into — a foreign row. Shared by
/// [`reconcile`] (an unclaimed bind is what makes a foreign row) and
/// [`unclaimed_on_combo`] (what a foreign "turn off" is allowed to record
/// as `removed`): [`Claims::mask`]. With it, for [`reconcile`]'s own
/// family-row loop, each loaded family's own members' *effective* combos —
/// keyed by `(source, family id)`, in `n` order, since `reconcile` walks
/// `catalogs.families()` again afterwards to build the actual [`Row`]s and
/// needs to look its own family's claims back up.
struct Claims {
    mask: Vec<bool>,
    family_combos: std::collections::HashMap<(String, String), Vec<Combo>>,
    /// Which of `mask`'s claims were made by [`claim_family_members`]
    /// specifically, as opposed to a pre-bound catalog action or a
    /// `binds[]` entry (a review fix) —
    /// [`unclaimed_on_combo`] needs the distinction: a family member has no
    /// rebind of its own once the reload lands (`rebind_lines` only walks
    /// pre-bound actions), so it must go into `removed` right alongside a
    /// genuinely unclaimed bind, while a pre-bound/`binds[]` claim must
    /// not (it's rebound instead).
    family_claimed: Vec<bool>,
}

/// Computes every claim [`reconcile`] needs out of one live
/// snapshot: a pre-bound
/// catalog action's own effective combo+description, then each family's
/// own members (see [`claim_family_members`]), then a `binds[]` entry's own
/// keys+name — in that order, so a family never claims a bind an earlier,
/// higher-priority Hyprnux row already accounted for.
fn compute_claims(live: &[LiveBind], file: &KeybindsFile, catalogs: &Catalogs) -> Claims {
    let mut claimed = vec![false; live.len()];

    for (catalog, action) in catalogs.pre_bound() {
        let effective = file.effective_combos(&catalog.source, &action.id, &action.defaults);
        for (i, bind) in live.iter().enumerate() {
            if claimed[i] {
                continue;
            }
            let Some(bind_combo) = bind.combo() else {
                continue;
            };
            let matches = action.description.as_deref() == Some(bind.description.as_str())
                && effective
                    .iter()
                    .any(|text| Combo::parse(text).map(|c| c == bind_combo).unwrap_or(false));
            if matches {
                claimed[i] = true;
            }
        }
    }

    let mut family_combos = std::collections::HashMap::new();
    let mut family_claimed = vec![false; live.len()];
    for (catalog, family) in catalogs.families() {
        let before = claimed.clone();
        let combos = claim_family_members(live, &mut claimed, family, file);
        for i in 0..claimed.len() {
            if claimed[i] && !before[i] {
                family_claimed[i] = true;
            }
        }
        family_combos.insert((catalog.source.clone(), family.id.clone()), combos);
    }

    for bind in &file.binds {
        let bind_combo = Combo::parse(&bind.keys).ok();
        for (i, live_bind) in live.iter().enumerate() {
            if claimed[i] {
                continue;
            }
            let Some(bind_combo) = &bind_combo else { break };
            if live_bind.combo().as_ref() == Some(bind_combo) && live_bind.description == bind.name
            {
                claimed[i] = true;
            }
        }
    }

    Claims {
        mask: claimed,
        family_combos,
        family_claimed,
    }
}

/// Whether `bind` is exactly what a `disabled[]` entry recorded as
/// `removed` (same combo, submap and description) — a live bind the user
/// already turned off before, that Hyprland just hasn't stopped reporting
/// yet. A family must never claim one of these: claiming it would hide it
/// from [`reconcile`]'s own disabled-row pass, which needs to see it
/// unclaimed to tell "still reported, not yet turned off" from "gone" (see
/// that pass's own doc).
fn is_disabled_bind(file: &KeybindsFile, bind: &LiveBind) -> bool {
    let Some(combo) = bind.combo() else {
        return false;
    };
    file.disabled.iter().any(|entry| {
        entry.combo() == combo
            && entry
                .removed
                .iter()
                .any(|r| r.description == bind.description && r.submap == bind.submap)
    })
}

/// Claims at most one live bind per family member (a review
/// fix): preferring the bind whose description matches that
/// member's own expanded template — it survives a hand-edited config that
/// moved the bind to a different key — and falling back to a bare combo
/// match only when *nothing* claimed that member by description yet. A
/// live bind that merely shares a member's declared combo, once that
/// member is already claimed by description, is left alone: it's a
/// genuinely different bind (someone else's shortcut squatting on the same
/// physical key), and must stay a foreign row so [`mark_conflicts`] can
/// flag it — silently absorbing it would hide exactly the conflict the
/// rule "or whose combo equals a member combo" exists
/// alongside, not replace it. Only ever considers a main-submap bind (a
/// family is never rebound inside one) that no `disabled[]` entry already
/// covers ([`is_disabled_bind`]).
///
/// Two passes, not one (review fix): every member's own description match
/// is claimed first, across the *whole* family, before any member's combo
/// fallback runs. A single pass going member by member let an earlier
/// member's combo fallback steal a live bind that actually belongs to a
/// later member by description — reachable whenever an earlier member has
/// no bind of its own and a hand-edited config left a later member's moved
/// bind sitting on that earlier member's declared combo. "Falls back only
/// when nothing claimed that member by description yet" means nothing in
/// the whole family, not just nothing claimed so far in `n` order.
///
/// A member's description match also claims every *other* unclaimed live
/// bind with that same description and combo (an exact duplicate — e.g.
/// Hyprland reporting one `bind =` line twice, from a base config plus a
/// user override of the same line): otherwise the duplicate is left as a
/// foreign row whose description only differs from the family's own by
/// `{n}` already being expanded, and [`mark_conflicts`] flags it as
/// conflicting with the very family it's a copy of. A bind that merely
/// shares the combo with a *different* description is never swept in this
/// way — that's still someone else's shortcut squatting on the same key.
///
/// Returns each member's own effective combo, in `n` order (re-sorted here
/// rather than trusted from `family.members` — see that field's own doc):
/// the live bind's own combo when claimed by description, else the
/// member's declared catalog combo — what [`reconcile`]'s own family row
/// shows as `Row::keys` and [`mark_conflicts`] treats as the row's own
/// combo set, so a member a hand-edited config moved to a different key is
/// tracked at *that* key, not the one nothing lives on anymore.
fn claim_family_members(
    live: &[LiveBind],
    claimed: &mut [bool],
    family: &Family,
    file: &KeybindsFile,
) -> Vec<Combo> {
    let mut members: Vec<&FamilyMember> = family.members.iter().collect();
    members.sort_by_key(|member| member.n);

    // Pass 1: every member's own description match, across the whole
    // family, before any combo fallback (see the doc above).
    let mut by_description: Vec<Option<Combo>> = vec![None; members.len()];
    for (m, member) in members.iter().enumerate() {
        let expected_description = expand_family_description(family, member.n);
        let found = live.iter().enumerate().find(|(i, bind)| {
            !claimed[*i]
                && bind.submap.is_empty()
                && bind.description == expected_description
                && !is_disabled_bind(file, bind)
        });
        let Some((i, bind)) = found else { continue };
        claimed[i] = true;
        let combo = bind.combo();
        by_description[m] = combo
            .clone()
            .or(Some(Combo::parse(&member.combo).expect(
                "a loaded family's member combos are validated at load time",
            )));
        // An exact duplicate of this same bind — same description *and*
        // combo — is claimed too, so it never becomes a foreign row
        // "conflicting" with the family it's a copy of.
        if let Some(combo) = combo {
            for (i, other) in live.iter().enumerate() {
                if !claimed[i]
                    && other.submap.is_empty()
                    && other.description == expected_description
                    && other.combo().as_ref() == Some(&combo)
                    && !is_disabled_bind(file, other)
                {
                    claimed[i] = true;
                }
            }
        }
    }

    // Pass 2: a bare combo fallback for whichever members nothing claimed
    // by description in pass 1.
    members
        .iter()
        .enumerate()
        .map(|(m, member)| {
            if let Some(combo) = &by_description[m] {
                return combo.clone();
            }
            let declared = Combo::parse(&member.combo)
                .expect("a loaded family's member combos are validated at load time");
            let by_combo = live.iter().enumerate().find(|(i, bind)| {
                !claimed[*i]
                    && bind.submap.is_empty()
                    && bind.combo().as_ref() == Some(&declared)
                    && !is_disabled_bind(file, bind)
            });
            if let Some((i, _)) = by_combo {
                claimed[i] = true;
            }
            declared
        })
        .collect()
}

/// A family member's own expanded description:
/// the template with `{n}` replaced by `n` — e.g. `"Workspace: Go to
/// workspace {n}"` at `n = 3` becomes `"Workspace: Go to workspace 3"`.
fn expand_family_description(family: &Family, n: u32) -> String {
    family.description.replace("{n}", &n.to_string())
}

/// Every main-submap live bind on `combo` that a foreign row's "turn
/// off" (the `enabled` invocation) is allowed to record in a
/// fresh `disabled[]` entry's `removed` — what stays *unaccounted for*
/// once the reload lands with the whole combo unbound (`generate::
/// keybinds_lua`'s `hl.unbind` acts on the combo, not one description at a
/// time): a genuinely unclaimed bind, or one a family claimed (a review
/// fix — a family member has no rebind of its own,
/// unlike a pre-bound catalog action or a `binds[]` entry, which
/// `rebind_lines`/`yours_lines` bind again once the reload lands, so
/// *those* claims are excluded here). Leaving a family-claimed bind out
/// used to silently kill it with no "off" row to show for it and no way
/// to turn it back on without also re-enabling the unrelated foreign bind
/// that shared its combo. Identical `(description, submap)` pairs (a
/// press/release pair, same as [`reconcile`]'s own row grouping) collapse
/// into one [`RemovedBind`]. A bind in another submap is never recorded:
/// it is never a row, so it has no "off" row to come back from (the
/// unbind may still remove it: [`Row::off_stops_others`] says so first).
/// The rows `state` sends carry it ([`Unmarked::removed`]); this one call
/// is for the tests.
#[cfg(test)]
pub fn unclaimed_on_combo(
    live: &[LiveBind],
    file: &KeybindsFile,
    catalogs: &Catalogs,
    combo: &Combo,
) -> Vec<RemovedBind> {
    removed_on_combo(live, &compute_claims(live, file, catalogs), combo)
}

/// [`unclaimed_on_combo`] on claims already computed — [`reconcile`] asks it
/// for every foreign row's [`Row::off_stops_others`] off one snapshot.
fn removed_on_combo(live: &[LiveBind], claims: &Claims, combo: &Combo) -> Vec<RemovedBind> {
    let mut removed: Vec<RemovedBind> = Vec::new();
    for (i, bind) in live.iter().enumerate() {
        if !bind.in_main_submap() || bind.combo().as_ref() != Some(combo) {
            continue;
        }
        if claims.mask[i] && !claims.family_claimed[i] {
            continue;
        }
        let candidate = RemovedBind {
            description: bind.description.clone(),
            submap: bind.submap.clone(),
        };
        if !removed.contains(&candidate) {
            removed.push(candidate);
        }
    }
    removed
}

/// Reconciles a live snapshot against the model into the rows a page shows,
/// the exact clashes marked (the `dump` command). The
/// conflicts only a keyboard layout shows are Settings' own: it
/// knows the person's layout, this utility does not.
pub fn reconcile(
    live: &[LiveBind],
    file: &KeybindsFile,
    catalogs: &Catalogs,
    probe: ProbeInfo<'_>,
) -> Rows {
    let (mut built, _) = build(live, file, catalogs, probe);
    mark_conflicts(&mut built);
    let mut rows = Rows::default();
    for item in built {
        if item.main {
            rows.main.push(item.row);
        } else {
            rows.other.push(item.row);
        }
    }
    rows
}

/// One row as the `state` command sends it: before any conflict is
/// marked (`warning` false, no `shared_combo`, its own subtitle), with
/// what Settings needs to mark them itself, the keyboard layout's
/// included, and to turn a foreign row off.
#[derive(Debug, Clone, PartialEq)]
pub struct Unmarked {
    pub row: Row,
    /// Its one combo (`None`: an unknown key, or a family, whose combos
    /// are its `keys`).
    pub combo: Option<Combo>,
    pub submap: String,
    pub non_consuming: bool,
    /// Two rows of the same description never clash.
    pub description: String,
    /// The page's own list (`true`) or "Shortcuts without a name".
    pub main: bool,
    /// Whether a conflict may replace its subtitle (a "yours" row's kind).
    pub replaceable_subtitle: bool,
    /// An on foreign row: what turning it off records in its
    /// `disabled[]` entry's `removed` ([`unclaimed_on_combo`]). Empty for
    /// every other row.
    pub removed: Vec<RemovedBind>,
}

/// [`reconcile`]'s rows, in the same order, unmarked, the page's list and
/// the other one in one sequence (`Unmarked::main` tells them apart).
pub fn reconcile_unmarked(
    live: &[LiveBind],
    file: &KeybindsFile,
    catalogs: &Catalogs,
    probe: ProbeInfo<'_>,
) -> Vec<Unmarked> {
    let (built, claims) = build(live, file, catalogs, probe);
    built
        .into_iter()
        .map(|item| {
            let removed = match (&item.row.kind, &item.combo) {
                (RowKind::Foreign, Some(combo)) if item.row.enabled == Some(true) => {
                    removed_on_combo(live, &claims, combo)
                }
                _ => Vec::new(),
            };
            Unmarked {
                row: item.row,
                combo: item.combo,
                submap: item.submap,
                non_consuming: item.non_consuming,
                description: item.description,
                main: item.main,
                replaceable_subtitle: item.replaceable_subtitle,
                removed,
            }
        })
        .collect()
}

/// Every row, before the conflicts are marked, and the claims they were
/// built from.
fn build(
    live: &[LiveBind],
    file: &KeybindsFile,
    catalogs: &Catalogs,
    probe: ProbeInfo<'_>,
) -> (Vec<Built>, Claims) {
    let claims = compute_claims(live, file, catalogs);
    let mut claimed = claims.mask.clone();

    // Every category the loaded catalogs'
    // own pre-bound actions or families already use — feeds
    // `foreign_title_subtitle`'s own "drop the redundant prefix" rule
    // below, so a foreign row's subtitle only repeats its category when
    // that category isn't already the reason it has its own group header.
    let known_categories: HashSet<String> = catalogs
        .pre_bound()
        .filter_map(|(_, action)| action.description.as_deref())
        .filter_map(category_from_description)
        .chain(
            catalogs
                .families()
                .filter_map(|(_, family)| category_from_description(&family.description)),
        )
        .collect();

    let mut hyprnux_rows = Vec::new();
    for (catalog, action) in catalogs.pre_bound() {
        let effective = file.effective_combos(&catalog.source, &action.id, &action.defaults);
        let enabled = !matches!(
            file.override_for(&catalog.source, &action.id),
            Some(Override::Off)
        );
        let mut subtitle = None;
        if effective
            .iter()
            .any(|e| probe.failed.iter().any(|f| f == e))
        {
            subtitle = Some(LiveText::key("settings.keybinds.rejected"));
        }
        hyprnux_rows.push(Built {
            row: Row {
                id: format!("a:{}:{}", catalog.source, action.id),
                kind: RowKind::Hyprnux {
                    source: catalog.source.clone(),
                    id: action.id.clone(),
                    modifier_tap: action.is_modifier_tap,
                },
                title: label_text(&action.label),
                subtitle,
                keys: effective.clone(),
                enabled: Some(enabled),
                warning: false,
                category: action
                    .description
                    .as_deref()
                    .and_then(category_from_description),
                search_terms: action.description.clone().into_iter().collect(),
                shared_combo: None,
                off_stops_others: false,
            },
            combo: effective.first().and_then(|t| Combo::parse(t).ok()),
            submap: String::new(),
            non_consuming: false,
            description: action.description.clone().unwrap_or_default(),
            main: true,
            sort_key: (String::new(), String::new()),
            replaceable_subtitle: false,
        });
    }

    let mut yours_rows = Vec::new();
    for bind in &file.binds {
        let bind_combo = Combo::parse(&bind.keys).ok();
        let mut subtitle = default_bind_subtitle(&bind.action);
        // The kind subtitle above is the only one a conflict may still
        // overwrite — an overlay set below always wins.
        let mut replaceable_subtitle = subtitle.is_some();
        if probe.failed.iter().any(|f| f == &bind.keys) {
            subtitle = Some(LiveText::key("settings.keybinds.rejected"));
            replaceable_subtitle = false;
        } else if let Action::Catalog { source, id } = &bind.action {
            // A catalog action that is gone (its package removed, or the id
            // dropped from its JSON) leaves the bind unbacked: "action
            // indisponible", not a row that looks live.
            if catalogs.action(source, id).is_none() {
                subtitle = Some(LiveText::key("settings.keybinds.missingAction"));
                replaceable_subtitle = false;
            }
        }
        yours_rows.push(Built {
            row: Row {
                id: format!("b:{}", bind.id),
                kind: RowKind::Yours {
                    bind_id: bind.id.clone(),
                },
                title: LiveText::literal(bind.name.clone()),
                subtitle,
                keys: vec![bind.keys.clone()],
                enabled: Some(bind.enabled),
                warning: false,
                category: yours_category(&bind.action, catalogs),
                search_terms: yours_search_terms(&bind.action, catalogs),
                shared_combo: None,
                off_stops_others: false,
            },
            combo: bind_combo,
            submap: String::new(),
            non_consuming: false,
            description: bind.name.clone(),
            main: true,
            sort_key: (String::new(), String::new()),
            replaceable_subtitle,
        });
    }

    // One locked, read-only row per declared
    // family — always shown (like a Hyprnux row, regardless of what the
    // live snapshot reports), claiming its members' live binds above so
    // they never also surface as separate foreign rows.
    let mut family_rows = Vec::new();
    for (catalog, family) in catalogs.families() {
        // Re-sorted here rather than trusted from `family.members` (see
        // that field's own doc) — `n` order, regardless of declaration
        // order.
        let mut members: Vec<&FamilyMember> = family.members.iter().collect();
        members.sort_by_key(|member| member.n);
        let search_terms = members
            .iter()
            .map(|member| expand_family_description(family, member.n))
            .collect();
        // Review fix: each member's own *effective* combo — the live bind's
        // own key when a hand-edited config moved it, else the member's
        // declared one — computed once, alongside `claimed`, by
        // `claim_family_members` above; falls back to the declared combos
        // if this family is somehow missing from `claims` (never happens:
        // both loops walk `catalogs.families()` the same way), so a stale
        // lookup degrades to the old behavior rather than panicking.
        let effective_combos = claims
            .family_combos
            .get(&(catalog.source.clone(), family.id.clone()));
        let keys = match effective_combos {
            Some(combos) => combos.iter().map(Combo::canonical_text).collect(),
            None => members.iter().map(|m| m.combo.clone()).collect(),
        };
        family_rows.push(Built {
            row: Row {
                id: format!("fam:{}:{}", catalog.source, family.id),
                kind: RowKind::Family {
                    source: catalog.source.clone(),
                    id: family.id.clone(),
                },
                title: label_text(&family.label),
                subtitle: None,
                // Every member's own *effective* combo, in `n` order — a
                // key search (a key query equal to ANY member
                // combo matches the family row) reads this list directly,
                // so it must carry all of them, not just the two the
                // renderer draws as a compact range
                // (`controls::list::live::ListView::key_range`).
                keys,
                enabled: Some(true),
                warning: false,
                category: category_from_description(&family.description),
                search_terms,
                shared_combo: None,
                off_stops_others: false,
            },
            // No *single* combo of its own (it has a whole set of them) —
            // `mark_conflicts`/`row_combos` reads `row.keys` instead for a
            // `Family` row, so this stays `None` without opting it out of
            // conflict detection (see `row_combos`'s own doc).
            combo: None,
            submap: String::new(),
            non_consuming: false,
            description: family.description.clone(),
            main: true,
            sort_key: (String::new(), String::new()),
            replaceable_subtitle: false,
        });
    }

    // Turned-off foreign rows: a `disabled` combo
    // whose live bind Hyprland no longer reports becomes a synthesized
    // "off" row; one still reported while the current generation is
    // loaded is suppressed from the ordinary foreign list below and shown
    // "off" with a failure subtitle instead.
    let (_, expected_generation) = generate::keybinds_lua(file, catalogs);
    let generation_loaded = probe.generation == Some(expected_generation.as_str());
    let mut foreign_rows = Vec::new();
    for entry in &file.disabled {
        let combo = entry.combo();
        // A submap bind is never a row, but an entry whose `removed` names
        // only submap binds keeps their off rows: it still unbinds its
        // combo, and turning one back on is the only way to stop it.
        let names_main = entry.removed.iter().any(|r| r.submap.is_empty());
        for removed in &entry.removed {
            if names_main && !removed.submap.is_empty() {
                continue;
            }
            let still_reported = live.iter().enumerate().position(|(i, bind)| {
                !claimed[i]
                    && bind.combo().as_ref() == Some(&combo)
                    && bind.submap == removed.submap
                    && bind.description == removed.description
            });
            match still_reported {
                Some(i) if generation_loaded => {
                    claimed[i] = true;
                    foreign_rows.push(disabled_row(
                        &combo,
                        removed,
                        Some(LiveText::key("settings.keybinds.notTurnedOff")),
                        &known_categories,
                    ));
                }
                Some(_) => {
                    // Not yet reflected in the live session: left to show
                    // as an ordinary (still "on") foreign row below.
                }
                None => foreign_rows.push(disabled_row(&combo, removed, None, &known_categories)),
            }
        }
    }

    // Ordinary foreign rows: every still-unclaimed main-submap live bind,
    // grouped so a press/release pair (or any other exact duplicate)
    // collapses into one row. A bind in any other
    // submap is never a row (the shell's cheatsheet skips it too): its
    // turn-off could only unbind the combo, the main submap's own bind
    // included.
    let mut groups: BTreeMap<ForeignGroupKey, Vec<&LiveBind>> = BTreeMap::new();
    for (i, bind) in live.iter().enumerate() {
        if claimed[i] || !bind.in_main_submap() {
            continue;
        }
        let key = (
            bind.combo().map(|c| (c.modmask, c.key.to_lowercase())),
            bind.submap.clone(),
            bind.description.clone(),
        );
        groups.entry(key).or_default().push(bind);
    }
    for (_, mut members) in groups {
        let mut n = 0usize;
        while let Some(first) = members.pop() {
            if let Some(pos) = members.iter().position(|b| b.release != first.release) {
                members.remove(pos);
            }
            foreign_rows.push(foreign_row(first, n, &known_categories));
            n += 1;
        }
    }
    foreign_rows.sort_by(|a, b| a.sort_key.cmp(&b.sort_key));
    // What a foreign row's "turn off" (the whole combo) stops
    // besides itself, for the switch's confirmation: another main-submap
    // bind it records, or a bind in a submap the unbind reaches.
    for item in &mut foreign_rows {
        let Some(combo) = item
            .combo
            .as_ref()
            .filter(|_| item.row.enabled == Some(true))
        else {
            continue;
        };
        item.row.off_stops_others = removed_on_combo(live, &claims, combo)
            .iter()
            .any(|removed| {
                removed.description != item.description || removed.submap != item.submap
            })
            || live.iter().any(|bind| {
                !bind.in_main_submap()
                    && bind.reached_by_settings_unbind()
                    && bind.combo().as_ref() == Some(combo)
            });
    }

    let mut built: Vec<Built> = Vec::new();
    built.append(&mut hyprnux_rows);
    built.append(&mut yours_rows);
    built.append(&mut family_rows);
    built.append(&mut foreign_rows);
    (built, claims)
}

/// Every combo a row occupies, for [`mark_conflicts`]: an ordinary row's
/// own single `Built::combo` (0 or 1 — unchanged from before this
/// existed), or — the families rule "`mark_conflicts` treats every
/// member combo as one of the row's combos" — every one of a family row's
/// own members (parsed from `Row::keys`, which carries all of them; see
/// its own doc).
fn row_combos(built: &Built) -> Vec<Combo> {
    if matches!(built.row.kind, RowKind::Family { .. }) {
        built
            .row
            .keys
            .iter()
            .filter_map(|k| Combo::parse(k).ok())
            .collect()
    } else {
        built.combo.clone().into_iter().collect()
    }
}

/// Conflicts: every enabled, main-submap row whose
/// combo is shared with another such row (neither `non_consuming`, and
/// their descriptions differ) gets `warning: true` and a `sharedWith(Many)`
/// subtitle — unless a higher-priority overlay already occupies the
/// subtitle (`rejected`/`missingAction`/`notTurnedOff`). A family
/// row's *own* combo set is every one of its members
/// (`row_combos`) — a user bind on just one of them (e.g. Super+3) still
/// marks both rows, without enumerating the other nine as separate
/// conflicts (only the row(s) that actually clash ever count).
///
/// Two rows that are one key only in the person's layout
/// (`sameKeyInLayout`) are Settings' to mark: it knows the layout.
fn mark_conflicts(built: &mut [Built]) {
    // Every row's own combo set, computed exactly once (rather than
    // re-parsing a family row's whole `Row::keys` on every comparison in
    // the O(n²) loop below, once per candidate pair and again in the
    // `find`).
    let combos: Vec<Vec<Combo>> = built.iter().map(row_combos).collect();
    let candidates: Vec<usize> = (0..built.len())
        .filter(|&i| {
            !combos[i].is_empty()
                && built[i].row.enabled == Some(true)
                && built[i].submap.is_empty()
        })
        .collect();
    // Row `i`'s combo that clashes with row `j`.
    let clash = |i: usize, j: usize| -> Option<Combo> {
        combos[i].iter().find(|ci| combos[j].contains(ci)).cloned()
    };
    let mut subtitles: Vec<(usize, LiveText)> = Vec::new();
    for &i in &candidates {
        let others: Vec<(usize, Combo)> = candidates
            .iter()
            .copied()
            .filter(|&j| {
                j != i
                    && !built[i].non_consuming
                    && !built[j].non_consuming
                    && built[i].description != built[j].description
            })
            .filter_map(|j| Some((j, clash(i, j)?)))
            .collect();
        let Some((first, first_combo)) = others.first() else {
            continue;
        };
        built[i].row.warning = true;
        // The specific combo that's actually in conflict (a family's own
        // ⚠ button key-searches this, so it must name the clashing member,
        // not just its first one). With more than one distinct clashing
        // combo (two different members each clash with a different row),
        // only the first is named here — a known limitation (found in
        // review): `sharedCombo` is a single facet value,
        // and the subtitle already says "Also used by N" without
        // enumerating them, so a manifest's "show both" button only ever
        // reaches one of the clashes.
        let shared_combo = combos[i]
            .iter()
            .find(|ci| others.iter().any(|(j, _)| combos[*j].contains(ci)))
            .unwrap_or(first_combo);
        built[i].row.shared_combo = Some(shared_combo.canonical_text());
        let subtitle = match others.as_slice() {
            [_] => LiveText::key("settings.keybinds.sharedWith")
                .with("name", built[*first].row.title.clone()),
            _ => LiveText::key("settings.keybinds.sharedWithMany").with_count(others.len() as f64),
        };
        subtitles.push((i, subtitle));
    }
    for (i, subtitle) in subtitles {
        // The conflict subtitle outranks a "yours"
        // row's own kind subtitle ("Opens an app"/"Runs a command") — the
        // leading icon already shows the kind — but never a
        // higher-priority overlay, nor a foreign row's own prefix/mode
        // subtitle (`foreign_title_subtitle` is not changed here).
        if built[i].row.subtitle.is_none() || built[i].replaceable_subtitle {
            built[i].row.subtitle = Some(subtitle);
        }
    }
}

/// `$key` labels a catalog stores become a resolvable
/// [`LiveText`] key, stripping the leading `$` — `LiveText::key` adds its
/// own. `pub(crate)`: `source.rs`'s `"actions"` `optionsFrom` resolves a catalog action's own label the same way.
pub(crate) fn label_text(label: &str) -> LiveText {
    LiveText::key(label.strip_prefix('$').unwrap_or(label))
}

/// A "yours" row's default subtitle, before any status overlay: what kind
/// of action it is. A `catalog` action gets none here (its own label would
/// be redundant with `settings.shortcuts.form.action`'s own picker text —
/// left to the renderer).
fn default_bind_subtitle(action: &Action) -> Option<LiveText> {
    match action {
        Action::App { .. } => Some(LiveText::key("settings.keybinds.opensApp")),
        Action::Command { .. } => Some(LiveText::key("settings.keybinds.runsCommand")),
        Action::Catalog { .. } => None,
    }
}

/// Splits a description into `(subtitle, title)` when it matches
/// `^([^:]{1,24}): (.+)$` (e.g. `"App: Code
/// editor"` → subtitle `"App"`, title `"Code editor"`).
fn split_prefixed(description: &str) -> Option<(&str, &str)> {
    let idx = description.find(": ")?;
    let prefix = &description[..idx];
    let rest = &description[idx + 2..];
    if prefix.is_empty() || prefix.chars().count() > 24 || rest.is_empty() {
        return None;
    }
    Some((prefix, rest))
}

/// A foreign row's title/subtitle and its
/// alphabetical sort key.
///
/// The prefix subtitle is dropped once its
/// category is one `known_categories` names — a foreign row in that
/// category always lands inside that category's own group/sub-page, whose
/// header already says it ("Window: …" loses "Window"; "Games: …", whose
/// category no loaded catalog action or family uses, keeps "Games" — the
/// catch-all "Other" group it lands in says nothing about it otherwise).
fn foreign_title_subtitle(
    description: &str,
    submap: &str,
    known_categories: &HashSet<String>,
) -> (LiveText, Option<LiveText>, String) {
    let (title_text, prefix) = match split_prefixed(description) {
        Some((prefix, rest)) => (rest.to_string(), Some(prefix.to_string())),
        None => (description.to_string(), None),
    };
    let title = if title_text.is_empty() {
        LiveText::key("settings.keybinds.unnamed")
    } else {
        LiveText::literal(title_text.clone())
    };
    let category_known = category_from_description(description)
        .is_some_and(|category| known_categories.contains(&category));
    let subtitle = if !submap.is_empty() {
        Some(
            LiveText::key("settings.keybinds.otherMode")
                .with("mode", LiveText::literal(submap.to_string())),
        )
    } else if category_known {
        None
    } else {
        prefix.map(LiveText::literal)
    };
    (title, subtitle, title_text.to_lowercase())
}

fn foreign_row(bind: &LiveBind, n: usize, known_categories: &HashSet<String>) -> Built {
    let combo = bind.combo();
    let (title, subtitle, sort_title) =
        foreign_title_subtitle(&bind.description, &bind.submap, known_categories);
    let keys = combo
        .as_ref()
        .map(|c| vec![c.canonical_text()])
        .unwrap_or_default();
    let key_sort = keys.first().cloned().unwrap_or_default();
    let key_part = combo
        .as_ref()
        .map(|c| c.key.to_lowercase())
        .unwrap_or_default();
    Built {
        row: Row {
            id: format!(
                "f:{}|{}|{}|{}|{n}",
                bind.submap, bind.modmask, key_part, bind.description
            ),
            kind: RowKind::Foreign,
            title,
            subtitle,
            keys,
            enabled: combo.as_ref().map(|_| true),
            warning: false,
            category: category_from_description(&bind.description),
            search_terms: vec![bind.description.clone()],
            shared_combo: None,
            off_stops_others: false,
        },
        combo: combo.clone(),
        submap: bind.submap.clone(),
        non_consuming: bind.non_consuming,
        description: bind.description.clone(),
        main: bind.has_description() && bind.submap.is_empty(),
        sort_key: (sort_title, key_sort),
        replaceable_subtitle: false,
    }
}

fn disabled_row(
    combo: &Combo,
    removed: &RemovedBind,
    extra_subtitle: Option<LiveText>,
    known_categories: &HashSet<String>,
) -> Built {
    let (title, mut subtitle, sort_title) =
        foreign_title_subtitle(&removed.description, &removed.submap, known_categories);
    if extra_subtitle.is_some() {
        subtitle = extra_subtitle;
    }
    let keys = vec![combo.canonical_text()];
    Built {
        row: Row {
            // Review fix: the same id [`foreign_row`]'s `n = 0` gives the
            // same bind while it's still on, not a distinct `|off` one —
            // the on/off state already lives in `enabled`/`toggle`, and a
            // second, different id for the very same bind is what let it
            // vanish from a frozen search result (`ListView::frozen_shown`
            // matches by id) the moment it was turned off or back on.
            // `removed` is already deduped one-per-(description, submap)
            // by `unclaimed_on_combo`, the same granularity `n = 0` covers
            // for the ordinary (on) case.
            id: format!(
                "f:{}|{}|{}|{}|0",
                removed.submap,
                combo.modmask,
                combo.key.to_lowercase(),
                removed.description
            ),
            kind: RowKind::Foreign,
            title,
            subtitle,
            keys: keys.clone(),
            enabled: Some(false),
            warning: false,
            category: category_from_description(&removed.description),
            search_terms: vec![removed.description.clone()],
            shared_combo: None,
            off_stops_others: false,
        },
        combo: Some(combo.clone()),
        submap: removed.submap.clone(),
        non_consuming: false,
        description: removed.description.clone(),
        main: !removed.description.is_empty() && removed.submap.is_empty(),
        sort_key: (sort_title, keys.into_iter().next().unwrap_or_default()),
        replaceable_subtitle: false,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::catalog::{Catalog, CatalogAction, Catalogs, Dispatch, FamilyMember};
    use crate::model::{Bind, DisabledCombo};

    fn live_bind(modmask: u32, key: &str, submap: &str, description: &str) -> LiveBind {
        LiveBind {
            modmask,
            key: key.to_string(),
            keycode: 0,
            submap: submap.to_string(),
            description: description.to_string(),
            mouse: false,
            release: false,
            non_consuming: false,
            catch_all: false,
            ..LiveBind::default()
        }
    }

    fn shell_catalog() -> Catalogs {
        Catalogs {
            sources: vec![Catalog {
                source: "hyprnux-shell".to_string(),
                actions: vec![
                    CatalogAction {
                        id: "controlCenterToggle".to_string(),
                        label: "$shell.shortcuts.controlCenterToggle".to_string(),
                        dispatch: Dispatch::Global("quickshell:controlCenterToggle".to_string()),
                        defaults: vec!["SUPER + C".to_string()],
                        description: Some("Shell: Toggle control center".to_string()),
                        is_modifier_tap: false,
                        prebound: false,
                        flags: Vec::new(),
                    },
                    CatalogAction {
                        id: "launcherTap".to_string(),
                        label: "$shell.shortcuts.launcherTap".to_string(),
                        dispatch: Dispatch::Global("quickshell:launcherToggleRelease".to_string()),
                        defaults: vec![
                            "SUPER + Super_L".to_string(),
                            "SUPER + Super_R".to_string(),
                        ],
                        description: Some("Shell: Toggle launcher".to_string()),
                        is_modifier_tap: true,
                        prebound: false,
                        flags: Vec::new(),
                    },
                ],
                families: Vec::new(),
            }],
        }
    }

    fn no_probe() -> ProbeInfo<'static> {
        ProbeInfo::default()
    }

    // -- Category, yours category/search terms --

    #[test]
    fn category_from_description_trims_and_lowercases_the_prefix() {
        assert_eq!(
            category_from_description("Window: Close"),
            Some("window".to_string())
        );
        assert_eq!(
            category_from_description("  Shell:   Toggle control center"),
            Some("shell".to_string())
        );
        assert_eq!(
            category_from_description("Window:Close"),
            None,
            "no space after the colon: no prefix"
        );
        assert_eq!(
            category_from_description("Close window"),
            None,
            "no prefix at all"
        );
        assert_eq!(
            category_from_description(": Close"),
            None,
            "an empty prefix"
        );
        assert_eq!(category_from_description(""), None);
    }

    #[test]
    fn yours_category_is_a_fixed_word_for_app_and_command_the_action_s_own_prefix_for_a_catalog_one(
    ) {
        let catalogs = shell_catalog();
        assert_eq!(
            yours_category(
                &Action::App {
                    app: "org.mozilla.firefox".to_string()
                },
                &catalogs
            ),
            Some("app".to_string())
        );
        assert_eq!(
            yours_category(
                &Action::Command {
                    command: "notify-send hi".to_string()
                },
                &catalogs
            ),
            Some("utilities".to_string())
        );
        assert_eq!(
            yours_category(
                &Action::Catalog {
                    source: "hyprnux-shell".to_string(),
                    id: "controlCenterToggle".to_string(),
                },
                &catalogs
            ),
            Some("shell".to_string()),
            "a catalog action's row uses that action's own prefix, same as a Hyprnux row"
        );
        assert_eq!(
            yours_category(
                &Action::Catalog {
                    source: "unknown-source".to_string(),
                    id: "nope".to_string(),
                },
                &catalogs
            ),
            None,
            "an action the loaded catalogs don't know has no category"
        );
    }

    #[test]
    fn yours_search_terms_include_the_kind_word_and_a_catalog_action_s_own_description() {
        let catalogs = shell_catalog();
        assert_eq!(
            yours_search_terms(
                &Action::App {
                    app: "org.mozilla.firefox".to_string()
                },
                &catalogs
            ),
            vec!["app".to_string()]
        );
        assert_eq!(
            yours_search_terms(
                &Action::Command {
                    command: "notify-send hi".to_string()
                },
                &catalogs
            ),
            vec!["command".to_string()]
        );
        assert_eq!(
            yours_search_terms(
                &Action::Catalog {
                    source: "hyprnux-shell".to_string(),
                    id: "controlCenterToggle".to_string(),
                },
                &catalogs
            ),
            vec![
                "action".to_string(),
                "Shell: Toggle control center".to_string()
            ],
            "'shell' finds a yours row bound to a shell catalog action too"
        );
        assert_eq!(
            yours_search_terms(
                &Action::Catalog {
                    source: "unknown-source".to_string(),
                    id: "nope".to_string(),
                },
                &catalogs
            ),
            vec!["action".to_string()],
            "an unknown catalog action still gets the plain kind word"
        );
    }

    #[test]
    fn a_claimed_catalog_bind_does_not_also_become_a_foreign_row() {
        let live = vec![live_bind(64, "c", "", "Shell: Toggle control center")];
        let rows = reconcile(
            &live,
            &KeybindsFile::default(),
            &shell_catalog(),
            no_probe(),
        );
        assert_eq!(
            rows.main.len(),
            2,
            "one Hyprnux row per pre-bound action, no foreign row"
        );
        assert!(rows
            .main
            .iter()
            .all(|r| !matches!(r.kind, RowKind::Foreign)));
    }

    #[test]
    fn an_unclaimed_named_bind_splits_its_description() {
        let live = vec![live_bind(64, "e", "", "App: Code editor")];
        let rows = reconcile(
            &live,
            &KeybindsFile::default(),
            &Catalogs::default(),
            no_probe(),
        );
        let row = rows
            .main
            .iter()
            .find(|r| matches!(r.kind, RowKind::Foreign))
            .unwrap();
        assert_eq!(row.title, LiveText::literal("Code editor"));
        assert_eq!(row.subtitle, Some(LiveText::literal("App")));
    }

    /// A bind in any submap but the main one is never a row, whatever the
    /// submap's name (the shell's cheatsheet rule).
    #[test]
    fn a_submap_bind_is_never_a_row() {
        let live = vec![
            live_bind(0, "q", "lg", "Looking Glass reset"),
            live_bind(0, "q", "lg", ""),
            live_bind(
                72,
                "F1",
                "virtual-machine",
                "Utilities: Pass keys to a virtual machine",
            ),
            live_bind(64, "Left", "hyprnux-tour", "Window: Focus left"),
        ];
        let rows = reconcile(
            &live,
            &KeybindsFile::default(),
            &Catalogs::default(),
            no_probe(),
        );
        assert_eq!(rows, Rows::default());
    }

    /// The welcome tour's submap repeats the user's own keys (Super + Q,
    /// Super + arrows…): its copy makes no second row, no conflict, and no
    /// "stops others" on the main row — the tour is built after Settings'
    /// unbind runs, so turning the main row off never reaches it.
    #[test]
    fn a_tour_bind_mirroring_a_main_bind_makes_no_row() {
        let live = vec![
            live_bind(64, "Q", "", "Window: Close"),
            live_bind(64, "Q", "hyprnux-tour", "Window: Close"),
            live_bind(64, "Left", "", "Window: Focus left"),
            live_bind(64, "Left", "hyprnux-tour", "Tour: Focus left"),
        ];
        let rows = reconcile(
            &live,
            &KeybindsFile::default(),
            &Catalogs::default(),
            no_probe(),
        );
        assert!(rows.other.is_empty(), "{rows:?}");
        assert_eq!(rows.main.len(), 2, "{rows:?}");
        for row in &rows.main {
            assert!(!row.warning, "{row:?}");
            assert!(!row.off_stops_others, "{row:?}");
        }
    }

    /// The tour's whole submap, as the shell enters it: its mirrors of the
    /// user's keys (sharing their combos with main-submap binds), its
    /// replaced workspace keys, the always-kept volume key and its own
    /// Escape, all unclaimed. None of them makes a row, so none offers a
    /// switch whose `hl.unbind` would also remove the main-submap shortcut;
    /// the main rows stay as they are, with no conflict and no "stops
    /// others", and turning one off records only its own bind.
    #[test]
    fn the_tour_s_unclaimed_binds_make_no_row_and_leave_the_main_rows_alone() {
        let main = vec![
            live_bind(64, "Q", "", "Window: Close"),
            live_bind(64, "Left", "", "Window: Focus left"),
            live_bind(64, "1", "", "Workspace: Go to workspace one"),
            live_bind(0, "XF86AudioRaiseVolume", "", "Audio: Volume up"),
        ];
        let tour = vec![
            live_bind(64, "Q", "hyprnux-tour", "Shell: Tour: close the window"),
            live_bind(
                64,
                "Left",
                "hyprnux-tour",
                "Shell: Tour: focus the window on the left",
            ),
            live_bind(64, "1", "hyprnux-tour", "Shell: Tour: go to workspace 1"),
            live_bind(
                64,
                "KP_End",
                "hyprnux-tour",
                "Shell: Tour: go to workspace 1",
            ),
            live_bind(
                0,
                "XF86AudioRaiseVolume",
                "hyprnux-tour",
                "Audio: Volume up",
            ),
            live_bind(0, "Escape", "hyprnux-tour", "Shell: Tour: leave the tour"),
            live_bind(64, "Space", "hyprnux-tour", ""),
        ];
        let live: Vec<LiveBind> = main.iter().chain(&tour).cloned().collect();
        let file = KeybindsFile::default();
        let rows = reconcile(&live, &file, &Catalogs::default(), no_probe());
        let without_tour = reconcile(&main, &file, &Catalogs::default(), no_probe());
        assert_eq!(rows, without_tour, "the tour changes no row");
        assert!(rows.other.is_empty(), "{rows:?}");
        assert_eq!(rows.main.len(), main.len(), "{rows:?}");
        for row in &rows.main {
            assert!(!row.id.contains("hyprnux-tour"), "{row:?}");
            assert_eq!(row.enabled, Some(true), "{row:?}");
            assert!(!row.warning, "{row:?}");
            assert!(!row.off_stops_others, "{row:?}");
        }
        let combo = Combo::parse("SUPER + Q").expect("valid combo");
        assert_eq!(
            unclaimed_on_combo(&live, &file, &Catalogs::default(), &combo),
            vec![RemovedBind {
                description: "Window: Close".to_string(),
                submap: String::new(),
            }]
        );
    }

    /// Turning off a main row on a combo a submap also binds records only
    /// the main submap's bind: the submap's has no row to come back from.
    #[test]
    fn a_main_row_s_turn_off_never_records_a_submap_bind() {
        let live = vec![
            live_bind(72, "F1", "", "App: Something"),
            live_bind(
                72,
                "F1",
                "virtual-machine",
                "Utilities: Pass keys to a virtual machine",
            ),
            live_bind(72, "F1", "hyprnux-tour", "App: Something"),
        ];
        let combo = Combo::parse("SUPER + ALT + F1").expect("valid combo");
        let removed = unclaimed_on_combo(
            &live,
            &KeybindsFile::default(),
            &Catalogs::default(),
            &combo,
        );
        assert_eq!(
            removed,
            vec![RemovedBind {
                description: "App: Something".to_string(),
                submap: String::new(),
            }]
        );
    }

    /// `hl.unbind` removes a combo in every submap built before it:
    /// `virtual-machine` (layer 1) loses its Super + Alt + F1, the way out
    /// of that mode, so the main row on those keys warns; the tour (built
    /// after) keeps its copy, so a row the tour mirrors doesn't.
    #[test]
    fn a_main_row_warns_only_for_a_submap_its_unbind_reaches() {
        let live = vec![
            live_bind(72, "F1", "", "App: Something"),
            live_bind(
                72,
                "F1",
                "virtual-machine",
                "Utilities: Pass keys to a virtual machine",
            ),
            live_bind(64, "Q", "", "Window: Close"),
            live_bind(64, "Q", "hyprnux-tour", "Window: Close"),
        ];
        let rows = reconcile(
            &live,
            &KeybindsFile::default(),
            &Catalogs::default(),
            no_probe(),
        );
        let row = |description: &str| {
            rows.main
                .iter()
                .find(|r| r.search_terms.iter().any(|t| t == description))
                .unwrap_or_else(|| panic!("{description}: {rows:?}"))
        };
        assert!(row("App: Something").off_stops_others);
        assert!(!row("Window: Close").off_stops_others);
        assert_eq!(rows.main.len(), 2, "{rows:?}");
        assert!(rows.other.is_empty(), "{rows:?}");
    }

    /// A `disabled[]` entry naming a submap bind: its submap names are left
    /// out when it names a main-submap bind, and kept as its off row when it
    /// names none, so it can still be turned back on.
    #[test]
    fn an_older_entry_naming_a_submap_bind_keeps_a_way_back() {
        let mut file = KeybindsFile::default();
        file.disabled.push(DisabledCombo {
            modmask: 72,
            key: "F1".to_string(),
            removed: vec![RemovedBind {
                description: "Utilities: Pass keys to a virtual machine".to_string(),
                submap: "virtual-machine".to_string(),
            }],
        });
        file.disabled.push(DisabledCombo {
            modmask: 64,
            key: "E".to_string(),
            removed: vec![
                RemovedBind {
                    description: "App: Code editor".to_string(),
                    submap: String::new(),
                },
                RemovedBind {
                    description: "Grow".to_string(),
                    submap: "resize".to_string(),
                },
            ],
        });
        let rows = reconcile(&[], &file, &Catalogs::default(), no_probe());
        let off: Vec<&Row> = rows.main.iter().chain(&rows.other).collect();
        assert_eq!(off.len(), 2, "{rows:?}");
        assert!(off.iter().all(|r| r.enabled == Some(false)));
        assert!(off
            .iter()
            .any(|r| r.search_terms == ["Utilities: Pass keys to a virtual machine"]));
        assert!(off.iter().any(|r| r.search_terms == ["App: Code editor"]));
    }

    #[test]
    fn an_unnamed_bind_goes_to_other() {
        let live = vec![live_bind(72, "P", "", "")];
        let rows = reconcile(
            &live,
            &KeybindsFile::default(),
            &Catalogs::default(),
            no_probe(),
        );
        assert!(rows.main.is_empty());
        assert_eq!(
            rows.other[0].title,
            LiveText::key("settings.keybinds.unnamed")
        );
    }

    #[test]
    fn an_unknown_key_row_has_no_keys_and_no_toggle() {
        let live = vec![live_bind(0, "", "", "")];
        let rows = reconcile(
            &live,
            &KeybindsFile::default(),
            &Catalogs::default(),
            no_probe(),
        );
        let row = &rows.other[0];
        assert!(row.keys.is_empty());
        assert_eq!(row.enabled, None);
    }

    /// A Lua `code:` bind whose key `live_binds::enrich` filled in
    /// is an ordinary foreign row: keys, a toggle, a turn-off.
    #[test]
    fn a_code_bind_row_has_keys_and_a_toggle() {
        let live = vec![live_bind(64, "code:61", "", "Games: Pause")];
        let rows = reconcile(
            &live,
            &KeybindsFile::default(),
            &Catalogs::default(),
            no_probe(),
        );
        let row = &rows.main[0];
        assert_eq!(row.keys, ["SUPER + code:61"]);
        assert_eq!(row.enabled, Some(true));
        assert_eq!(row.id, "f:|64|code:61|Games: Pause|0");
    }

    /// A pre-bound catalog action whose default is a physical key
    /// claims its live bind (no foreign duplicate, no "Unknown key").
    #[test]
    fn a_pre_bound_code_action_claims_its_live_bind() {
        let catalogs = Catalogs {
            sources: vec![Catalog {
                source: "hyprnux-configs".to_string(),
                actions: vec![CatalogAction {
                    id: "workspaceLeft".to_string(),
                    label: "$configs.shortcuts.workspaceLeft".to_string(),
                    dispatch: Dispatch::Global("x".to_string()),
                    defaults: vec!["CTRL + SUPER + code:34".to_string()],
                    description: Some("Workspace: Focus left".to_string()),
                    is_modifier_tap: false,
                    prebound: false,
                    flags: Vec::new(),
                }],
                families: Vec::new(),
            }],
        };
        let live = vec![live_bind(68, "code:34", "", "Workspace: Focus left")];
        let rows = reconcile(&live, &KeybindsFile::default(), &catalogs, no_probe());
        assert_eq!(rows.main.len(), 1, "{:?}", rows.main);
        assert!(rows.other.is_empty());
        assert!(matches!(rows.main[0].kind, RowKind::Hyprnux { .. }));
        assert_eq!(rows.main[0].keys, ["CTRL + SUPER + code:34"]);
    }

    fn prebound_catalog() -> Catalogs {
        Catalogs {
            sources: vec![Catalog {
                source: "special".to_string(),
                actions: vec![CatalogAction {
                    id: "notes".to_string(),
                    label: "Notes".to_string(),
                    dispatch: Dispatch::Global("special:notes".to_string()),
                    defaults: Vec::new(),
                    description: Some("Workspace: Show or hide Notes".to_string()),
                    is_modifier_tap: false,
                    prebound: true,
                    flags: Vec::new(),
                }],
                families: Vec::new(),
            }],
        }
    }

    /// A `prebound` action with no defaults is a Hyprnux row with no keys:
    /// it claims no live bind and conflicts with none, not even one on
    /// keys it could be given later.
    #[test]
    fn a_prebound_action_with_no_defaults_is_a_row_with_no_keys() {
        let live = vec![live_bind(64, "n", "", "Notes: Open")];
        let rows = reconcile(
            &live,
            &KeybindsFile::default(),
            &prebound_catalog(),
            no_probe(),
        );
        let row = rows
            .main
            .iter()
            .find(|r| r.id == "a:special:notes")
            .expect("a Hyprnux row with no keys");
        assert!(row.keys.is_empty(), "{:?}", row.keys);
        assert_eq!(row.enabled, Some(true));
        assert_eq!(row.category.as_deref(), Some("workspace"));
        let all: Vec<&Row> = rows.main.iter().chain(&rows.other).collect();
        assert!(
            all.iter().any(|r| r.kind == RowKind::Foreign),
            "the live bind stays someone else's: {all:?}"
        );
        assert!(all.iter().all(|r| !r.warning), "{all:?}");
    }

    /// Once the user's override gives it keys, the row shows them and
    /// claims the live bind the package made on them.
    #[test]
    fn a_prebound_action_s_override_is_its_keys() {
        let mut file = KeybindsFile::default();
        file.overrides.insert(
            "special".to_string(),
            BTreeMap::from([(
                "notes".to_string(),
                Override::Combos(vec!["SUPER + N".to_string()]),
            )]),
        );
        let live = vec![live_bind(64, "n", "", "Workspace: Show or hide Notes")];
        let rows = reconcile(&live, &file, &prebound_catalog(), no_probe());
        assert_eq!(rows.main.len(), 1, "{:?}", rows.main);
        assert!(rows.other.is_empty(), "{:?}", rows.other);
        assert_eq!(rows.main[0].id, "a:special:notes");
        assert_eq!(rows.main[0].keys, ["SUPER + N"]);
    }

    fn yours_bind(keys: &str, name: &str) -> Bind {
        Bind {
            id: "b1".to_string(),
            keys: keys.to_string(),
            name: name.to_string(),
            enabled: true,
            action: Action::Command {
                command: "true".to_string(),
            },
        }
    }

    fn subtitle_key(row: &Row) -> Option<String> {
        row.subtitle.as_ref().map(|s| format!("{s:?}"))
    }

    /// An exact clash reads `sharedWith`.
    #[test]
    fn an_exact_clash_keeps_shared_with() {
        let live = vec![live_bind(64, "code:60", "", "Shell: Emoji picker")];
        let file = KeybindsFile {
            binds: vec![yours_bind("SUPER + code:60", "Mine")],
            ..KeybindsFile::default()
        };
        let rows = reconcile(&live, &file, &Catalogs::default(), no_probe());
        let yours = rows
            .main
            .iter()
            .find(|r| matches!(r.kind, RowKind::Yours { .. }))
            .unwrap();
        assert!(yours.warning);
        assert!(subtitle_key(yours).unwrap().contains("sharedWith"));
    }

    #[test]
    fn a_press_release_pair_collapses_into_one_row() {
        let a = live_bind(64, "c", "", "App: Terminal");
        let mut b = live_bind(64, "c", "", "App: Terminal");
        b.release = true;
        let rows = reconcile(
            &[a, b],
            &KeybindsFile::default(),
            &Catalogs::default(),
            no_probe(),
        );
        assert_eq!(rows.main.len(), 1, "press+release collapse into one row");
    }

    #[test]
    fn duplicate_binds_beyond_a_press_release_pair_get_distinct_ids() {
        let live = vec![
            live_bind(64, "c", "", "App: Terminal"),
            live_bind(64, "c", "", "App: Terminal"),
            live_bind(64, "c", "", "App: Terminal"),
        ];
        let rows = reconcile(
            &live,
            &KeybindsFile::default(),
            &Catalogs::default(),
            no_probe(),
        );
        // Three identical bindings, none a release-pair of another (all
        // `release: false`): each is its own row.
        assert_eq!(rows.main.len(), 3);
        let ids: HashSet<&str> = rows.main.iter().map(|r| r.id.as_str()).collect();
        assert_eq!(ids.len(), 3, "each duplicate gets a distinct id");
    }

    #[test]
    fn a_shared_combo_marks_both_rows_with_a_conflict() {
        let live = vec![
            live_bind(64, "c", "", "App: Code editor"),
            live_bind(64, "c", "", "Shell: Toggle control center"),
        ];
        let rows = reconcile(
            &live,
            &KeybindsFile::default(),
            &shell_catalog(),
            no_probe(),
        );
        let catalog_row = rows
            .main
            .iter()
            .find(|r| matches!(&r.kind, RowKind::Hyprnux { id, .. } if id == "controlCenterToggle"))
            .unwrap();
        let foreign_row = rows
            .main
            .iter()
            .find(|r| matches!(r.kind, RowKind::Foreign))
            .unwrap();
        assert!(catalog_row.warning);
        assert!(foreign_row.warning);
        assert_eq!(
            catalog_row.subtitle,
            Some(
                LiveText::key("settings.keybinds.sharedWith")
                    .with("name", foreign_row.title.clone())
            )
        );
    }

    #[test]
    fn a_modifier_tap_row_has_no_conflict_with_the_ordinary_key_it_is_never_bound_bare() {
        let live = vec![live_bind(64, "Super_L", "", "Shell: Toggle launcher")];
        let rows = reconcile(
            &live,
            &KeybindsFile::default(),
            &shell_catalog(),
            no_probe(),
        );
        let tap = rows
            .main
            .iter()
            .find(|r| matches!(&r.kind, RowKind::Hyprnux { modifier_tap, .. } if *modifier_tap))
            .unwrap();
        assert!(!tap.warning);
    }

    /// An `app` action with `defaults`+`description` is
    /// pre-bound (the base binds it through `hyprnux.lib.apps`), so it gets
    /// a "Hyprnux" row like any other.
    #[test]
    fn an_app_action_with_defaults_and_description_builds_a_hyprnux_row() {
        let catalogs = Catalogs {
            sources: vec![Catalog {
                source: "hyprnux-configs".to_string(),
                actions: vec![CatalogAction {
                    id: "terminal".to_string(),
                    label: "$configs.shortcuts.terminal".to_string(),
                    dispatch: Dispatch::App("terminal".to_string()),
                    defaults: vec!["SUPER + Return".to_string()],
                    description: Some("App: Terminal".to_string()),
                    is_modifier_tap: false,
                    prebound: false,
                    flags: Vec::new(),
                }],
                families: Vec::new(),
            }],
        };
        let rows = reconcile(&[], &KeybindsFile::default(), &catalogs, no_probe());
        assert_eq!(rows.main.len(), 1, "{rows:?}");
        assert!(
            matches!(&rows.main[0].kind, RowKind::Hyprnux { .. }),
            "{rows:?}"
        );
        assert_eq!(rows.main[0].keys, vec!["SUPER + Return".to_string()]);
    }

    #[test]
    fn a_disabled_combo_no_longer_reported_becomes_an_off_row() {
        let mut file = KeybindsFile::default();
        file.disabled.push(DisabledCombo {
            modmask: 64,
            key: "C".to_string(),
            removed: vec![RemovedBind {
                description: "App: Code editor".to_string(),
                submap: String::new(),
            }],
        });
        let rows = reconcile(&[], &file, &Catalogs::default(), no_probe());
        assert_eq!(rows.main.len(), 1);
        assert_eq!(rows.main[0].enabled, Some(false));
        assert_eq!(rows.main[0].title, LiveText::literal("Code editor"));
    }

    #[test]
    fn a_disabled_combo_still_reported_at_the_current_generation_says_so() {
        let mut file = KeybindsFile::default();
        file.disabled.push(DisabledCombo {
            modmask: 64,
            key: "C".to_string(),
            removed: vec![RemovedBind {
                description: "App: Code editor".to_string(),
                submap: String::new(),
            }],
        });
        let (_, generation) = generate::keybinds_lua(&file, &Catalogs::default());
        let live = vec![live_bind(64, "c", "", "App: Code editor")];
        let probe = ProbeInfo {
            generation: Some(&generation),
            failed: &[],
        };
        let rows = reconcile(&live, &file, &Catalogs::default(), probe);
        assert_eq!(
            rows.main.len(),
            1,
            "no separate ordinary foreign row for the same bind"
        );
        assert_eq!(rows.main[0].enabled, Some(false));
        assert_eq!(
            rows.main[0].subtitle,
            Some(LiveText::key("settings.keybinds.notTurnedOff"))
        );
    }

    #[test]
    fn a_disabled_combo_still_reported_before_the_reload_lands_shows_as_an_ordinary_row() {
        let mut file = KeybindsFile::default();
        file.disabled.push(DisabledCombo {
            modmask: 64,
            key: "C".to_string(),
            removed: vec![RemovedBind {
                description: "App: Code editor".to_string(),
                submap: String::new(),
            }],
        });
        let live = vec![live_bind(64, "c", "", "App: Code editor")];
        // No probe generation yet (stale/unknown): the live bind hasn't
        // actually been removed, so it's shown as it is, not as "off".
        let rows = reconcile(&live, &file, &Catalogs::default(), no_probe());
        assert_eq!(rows.main.len(), 1);
        assert_eq!(rows.main[0].enabled, Some(true));
    }

    #[test]
    fn keys_failed_by_hyprland_get_the_rejected_subtitle() {
        let mut file = KeybindsFile::default();
        file.binds.push(Bind {
            id: "b1".to_string(),
            keys: "SUPER + ALT + F".to_string(),
            name: "Firefox".to_string(),
            enabled: true,
            action: Action::App {
                app: "firefox.desktop".to_string(),
            },
        });
        let failed = vec!["SUPER + ALT + F".to_string()];
        let probe = ProbeInfo {
            generation: Some("g"),
            failed: &failed,
        };
        let rows = reconcile(&[], &file, &Catalogs::default(), probe);
        assert_eq!(
            rows.main[0].subtitle,
            Some(LiveText::key("settings.keybinds.rejected"))
        );
    }

    #[test]
    fn a_yours_bind_whose_catalog_action_is_gone_says_so() {
        let mut file = KeybindsFile::default();
        file.binds.push(Bind {
            id: "b1".to_string(),
            keys: "SUPER + ALT + L".to_string(),
            name: "Old action".to_string(),
            enabled: true,
            action: Action::Catalog {
                source: "hyprnux-shell".to_string(),
                id: "goneAction".to_string(),
            },
        });
        let rows = reconcile(&[], &file, &shell_catalog(), no_probe());
        let row = rows
            .main
            .iter()
            .find(|r| matches!(&r.kind, RowKind::Yours { bind_id } if bind_id == "b1"))
            .unwrap();
        assert_eq!(
            row.subtitle,
            Some(LiveText::key("settings.keybinds.missingAction"))
        );
    }

    /// A `binds[]` entry of an `app`-kind catalog action is live: it
    /// resolves and `generate.rs` binds it through the base, so its row
    /// carries no "action indisponible" subtitle.
    #[test]
    fn a_yours_bind_of_an_app_kind_action_is_not_missing() {
        let catalogs = Catalogs {
            sources: vec![Catalog {
                source: "hyprnux-configs".to_string(),
                actions: vec![CatalogAction {
                    id: "terminal".to_string(),
                    label: "$configs.shortcuts.terminal".to_string(),
                    dispatch: Dispatch::App("terminal".to_string()),
                    defaults: vec!["SUPER + Return".to_string()],
                    description: Some("App: Terminal".to_string()),
                    is_modifier_tap: false,
                    prebound: false,
                    flags: Vec::new(),
                }],
                families: Vec::new(),
            }],
        };
        let mut file = KeybindsFile::default();
        file.binds.push(Bind {
            id: "b1".to_string(),
            keys: "SUPER + ALT + T".to_string(),
            name: "Terminal again".to_string(),
            enabled: true,
            action: Action::Catalog {
                source: "hyprnux-configs".to_string(),
                id: "terminal".to_string(),
            },
        });
        let rows = reconcile(&[], &file, &catalogs, no_probe());
        let row = rows
            .main
            .iter()
            .find(|r| matches!(&r.kind, RowKind::Yours { bind_id } if bind_id == "b1"))
            .unwrap();
        assert_ne!(
            row.subtitle,
            Some(LiveText::key("settings.keybinds.missingAction"))
        );
    }

    #[test]
    fn app_and_command_yours_rows_get_their_default_subtitle() {
        let mut file = KeybindsFile::default();
        file.binds.push(Bind {
            id: "b1".to_string(),
            keys: "SUPER + ALT + F".to_string(),
            name: "Firefox".to_string(),
            enabled: true,
            action: Action::App {
                app: "firefox.desktop".to_string(),
            },
        });
        file.binds.push(Bind {
            id: "b2".to_string(),
            keys: "SUPER + ALT + B".to_string(),
            name: "Backup".to_string(),
            enabled: true,
            action: Action::Command {
                command: "~/bin/backup.sh".to_string(),
            },
        });
        let rows = reconcile(&[], &file, &Catalogs::default(), no_probe());
        assert_eq!(
            rows.main[0].subtitle,
            Some(LiveText::key("settings.keybinds.opensApp"))
        );
        assert_eq!(
            rows.main[1].subtitle,
            Some(LiveText::key("settings.keybinds.runsCommand"))
        );
    }

    #[test]
    fn foreign_rows_are_ordered_by_title() {
        let live = vec![
            live_bind(64, "z", "", "App: Zed"),
            live_bind(64, "a", "", "App: Alacritty"),
        ];
        let rows = reconcile(
            &live,
            &KeybindsFile::default(),
            &Catalogs::default(),
            no_probe(),
        );
        let titles: Vec<&LiveText> = rows.main.iter().map(|r| &r.title).collect();
        assert_eq!(
            titles,
            vec![&LiveText::literal("Alacritty"), &LiveText::literal("Zed")]
        );
    }

    /// A foreign row's own prefix subtitle
    /// is dropped once its category is one the loaded catalogs' own
    /// actions already use ("shell", via `shell_catalog`'s
    /// `controlCenterToggle`) — it always lands inside that category's own
    /// group/sub-page, whose header already says it. An unknown category
    /// ("games": no loaded action uses it) keeps its own prefix subtitle,
    /// since nothing else says what it is.
    #[test]
    fn a_foreign_row_s_prefix_subtitle_is_dropped_only_for_a_known_category() {
        let live = vec![
            live_bind(64, "z", "", "Shell: Toggle a different panel"),
            live_bind(64, "g", "", "Games: Pause"),
        ];
        let rows = reconcile(
            &live,
            &KeybindsFile::default(),
            &shell_catalog(),
            no_probe(),
        );
        let shell_row = rows
            .main
            .iter()
            .find(|r| r.title == LiveText::literal("Toggle a different panel"))
            .expect("the shell foreign row");
        assert_eq!(
            shell_row.subtitle, None,
            "\"shell\" is a category `shell_catalog`'s own controlCenterToggle uses"
        );
        let games_row = rows
            .main
            .iter()
            .find(|r| r.title == LiveText::literal("Pause"))
            .expect("the games foreign row");
        assert_eq!(
            games_row.subtitle,
            Some(LiveText::literal("Games")),
            "\"games\" isn't a category any loaded action uses, so its prefix stays"
        );
    }

    // -- Family rows --

    fn family_catalog() -> Catalogs {
        Catalogs {
            sources: vec![Catalog {
                source: "hyprnux-configs".to_string(),
                actions: Vec::new(),
                families: vec![Family {
                    id: "workspaceFocus".to_string(),
                    description: "Workspace: Go to workspace {n}".to_string(),
                    label: "$configs.shortcuts.workspaceFocus".to_string(),
                    members: vec![
                        // Declared out of `n` order on purpose: the row's
                        // own range must still show 1 .. 10.
                        FamilyMember {
                            n: 10,
                            combo: "SUPER + 0".to_string(),
                        },
                        FamilyMember {
                            n: 1,
                            combo: "SUPER + 1".to_string(),
                        },
                        FamilyMember {
                            n: 2,
                            combo: "SUPER + 2".to_string(),
                        },
                    ],
                }],
            }],
        }
    }

    /// A digit family declared by physical key shows its
    /// `code:` combos as keys (Settings' keycaps then read what the layout
    /// prints), and claims its enriched live binds by description.
    #[test]
    fn a_code_family_row_shows_its_code_keys() {
        let mut catalogs = family_catalog();
        let family = &mut catalogs.sources[0].families[0];
        for member in &mut family.members {
            member.combo = format!("SUPER + code:{}", 9 + member.n);
        }
        let live = vec![
            live_bind(64, "code:10", "", "Workspace: Go to workspace 1"),
            live_bind(64, "code:19", "", "Workspace: Go to workspace 10"),
        ];
        let rows = reconcile(&live, &KeybindsFile::default(), &catalogs, no_probe());
        assert_eq!(
            family_row(&rows).keys,
            ["SUPER + code:10", "SUPER + code:11", "SUPER + code:19"]
        );
        assert_eq!(rows.main.len(), 1, "both live binds claimed");
    }

    fn family_row(rows: &Rows) -> &Row {
        rows.main
            .iter()
            .find(|r| matches!(&r.kind, RowKind::Family { .. }))
            .expect("the family row")
    }

    /// Row building: one row,
    /// the range label (first .. last in `n` order, regardless of
    /// declaration order), category, and every member's own expanded
    /// description as a hidden search term.
    #[test]
    fn a_family_builds_one_row_with_the_range_label_and_search_terms() {
        let rows = reconcile(&[], &KeybindsFile::default(), &family_catalog(), no_probe());
        assert_eq!(
            rows.main
                .iter()
                .filter(|r| matches!(&r.kind, RowKind::Family { .. }))
                .count(),
            1,
            "exactly one row for the whole family"
        );
        let row = family_row(&rows);
        assert_eq!(row.id, "fam:hyprnux-configs:workspaceFocus");
        assert_eq!(row.title, LiveText::key("configs.shortcuts.workspaceFocus"));
        assert_eq!(
            row.keys,
            vec![
                "SUPER + 1".to_string(),
                "SUPER + 2".to_string(),
                "SUPER + 0".to_string(),
            ],
            "every member's own combo, in n order, not declaration order — a key search must \
             match any of them, not only the range's own two ends"
        );
        assert_eq!(
            (row.keys.first(), row.keys.last()),
            (
                Some(&"SUPER + 1".to_string()),
                Some(&"SUPER + 0".to_string())
            ),
            "the range label: the first member's key .. the last, in n order"
        );
        assert_eq!(row.category, Some("workspace".to_string()));
        assert_eq!(
            row.search_terms,
            vec![
                "Workspace: Go to workspace 1".to_string(),
                "Workspace: Go to workspace 2".to_string(),
                "Workspace: Go to workspace 10".to_string(),
            ],
            "in n order, same as the range's own two ends"
        );
    }

    /// The families rule "`mark_conflicts` treats every member combo
    /// as one of the row's combos" — a user's own bind on just one member
    /// (Super+2, not the family's own first/last) marks *both* rows,
    /// without enumerating the other nine members as conflicts too.
    #[test]
    fn a_user_bind_on_one_member_s_combo_conflicts_with_the_family_row() {
        let mut file = KeybindsFile::default();
        file.binds.push(Bind {
            id: "b1".to_string(),
            keys: "SUPER + 2".to_string(),
            name: "My Thing".to_string(),
            enabled: true,
            action: Action::Command {
                command: "true".to_string(),
            },
        });
        let rows = reconcile(&[], &file, &family_catalog(), no_probe());
        let family = family_row(&rows);
        assert!(family.warning, "one of the family's members clashes");
        assert_eq!(
            family.shared_combo,
            Some("SUPER + 2".to_string()),
            "names the specific member that's actually in conflict"
        );
        let yours = rows
            .main
            .iter()
            .find(|r| matches!(&r.kind, RowKind::Yours { .. }))
            .expect("the yours row");
        assert!(yours.warning, "both halves of the conflict warn");
    }

    /// Review fix: the family claims *at most one* live bind per member,
    /// preferring a description match — a live bind that only shares a
    /// member's combo, once that member is already claimed by another
    /// bind's matching description, is a genuinely different bind (someone
    /// else's shortcut on the same physical key) and must stay a foreign
    /// row, conflicting with the family the same as any other clash
    /// (`mark_conflicts`). Before this fix, the family's own "OR by combo"
    /// clause claimed *every* live bind on a member's combo, silently
    /// hiding this exact conflict.
    #[test]
    fn a_foreign_bind_sharing_a_claimed_member_s_combo_still_conflicts() {
        let live = vec![
            // The family's own genuine live representation of member 1
            // (claimed by its expanded description).
            live_bind(64, "1", "", "Workspace: Go to workspace 1"),
            // A different bind that merely happens to share that combo.
            live_bind(64, "1", "", "App: Something else"),
        ];
        let rows = reconcile(
            &live,
            &KeybindsFile::default(),
            &family_catalog(),
            no_probe(),
        );
        let family = family_row(&rows);
        assert!(family.warning, "a foreign bind still shares SUPER + 1");
        let foreign = rows
            .main
            .iter()
            .find(|r| matches!(r.kind, RowKind::Foreign))
            .expect("the second bind on the same combo stays its own foreign row");
        assert!(foreign.warning, "both halves of the conflict warn");
    }

    /// Review fix: a family member's own *effective* combo is the live
    /// bind's, once claimed by description — not the declared combo
    /// nothing lives on anymore — so `Row::keys` (and, through it,
    /// `mark_conflicts`/a key search) tracks a hand-moved member at its
    /// actual key.
    #[test]
    fn a_family_row_s_keys_use_a_member_s_live_combo_once_it_moved() {
        let live = vec![live_bind(64, "kp_1", "", "Workspace: Go to workspace 1")];
        let rows = reconcile(
            &live,
            &KeybindsFile::default(),
            &family_catalog(),
            no_probe(),
        );
        let row = family_row(&rows);
        assert!(
            row.keys.iter().any(|k| k == "SUPER + kp_1"),
            "{:?}",
            row.keys
        );
        assert!(
            !row.keys.iter().any(|k| k == "SUPER + 1"),
            "the declared combo nothing lives on anymore shouldn't still count: {:?}",
            row.keys
        );
    }

    /// The flip side of the above: once a member has moved off its
    /// declared combo, a different bind squatting on that now-vacated
    /// combo must not conflict with the family — it isn't actually shared
    /// with anything anymore (the old code
    /// still listed the declared combo, flagging a clash that no longer
    /// existed).
    #[test]
    fn a_bind_on_a_member_s_vacated_combo_does_not_conflict_with_the_family() {
        let live = vec![
            live_bind(64, "kp_1", "", "Workspace: Go to workspace 1"),
            live_bind(64, "1", "", "App: Something else"),
        ];
        let rows = reconcile(
            &live,
            &KeybindsFile::default(),
            &family_catalog(),
            no_probe(),
        );
        let family = family_row(&rows);
        assert!(
            !family.warning,
            "SUPER + 1 is free now: member 1 lives on kp_1"
        );
        let foreign = rows
            .main
            .iter()
            .find(|r| matches!(r.kind, RowKind::Foreign))
            .expect("the bind on the vacated combo");
        assert!(!foreign.warning);
    }

    /// A family whose members are declared `n = 1, 2, 3` on `SUPER +
    /// 1, 2, 3` — small and sequential, so a hand-edited config can shift
    /// every member's bind down by one and still leave every combo in
    /// play.
    fn three_member_family_catalog() -> Catalogs {
        Catalogs {
            sources: vec![Catalog {
                source: "hyprnux-configs".to_string(),
                actions: Vec::new(),
                families: vec![Family {
                    id: "workspaceFocus".to_string(),
                    description: "Workspace: Go to workspace {n}".to_string(),
                    label: "$configs.shortcuts.workspaceFocus".to_string(),
                    members: vec![
                        FamilyMember {
                            n: 1,
                            combo: "SUPER + 1".to_string(),
                        },
                        FamilyMember {
                            n: 2,
                            combo: "SUPER + 2".to_string(),
                        },
                        FamilyMember {
                            n: 3,
                            combo: "SUPER + 3".to_string(),
                        },
                    ],
                }],
            }],
        }
    }

    /// Review fix: claiming is two-pass. Member 1 has no bind of its own,
    /// and a hand-edited (shifted) config left member 2's bind on member
    /// 1's declared combo, and member 3's on member 2's — plus an
    /// unrelated foreign bind squatting on member 3's now-vacated combo.
    /// A single pass going member-by-member let member 1's combo fallback
    /// steal member 2's moved bind (before member 2 ever got its own
    /// description pass), then member 2's fallback steal member 3's, and
    /// finally member 3's own fallback silently swallow the foreign bind
    /// on its vacated combo — hiding it entirely and wrongly implying the
    /// family still lives on `SUPER + 3`.
    #[test]
    fn claiming_is_two_pass_so_an_earlier_member_s_fallback_never_steals_a_later_member_s_moved_bind(
    ) {
        let live = vec![
            live_bind(64, "1", "", "Workspace: Go to workspace 2"),
            live_bind(64, "2", "", "Workspace: Go to workspace 3"),
            live_bind(64, "3", "", "App: Something"),
        ];
        let rows = reconcile(
            &live,
            &KeybindsFile::default(),
            &three_member_family_catalog(),
            no_probe(),
        );
        let family = family_row(&rows);
        assert_eq!(
            family.keys,
            vec!["SUPER + 1", "SUPER + 1", "SUPER + 2"],
            "member 2 tracked at its real SUPER + 1, member 3 at its real SUPER + 2, member \
             1 (no bind) at its still-vacant declared SUPER + 1: {:?}",
            family.keys
        );
        let foreign = rows
            .main
            .iter()
            .find(|r| matches!(r.kind, RowKind::Foreign))
            .expect("the foreign bind on member 3's vacated combo must not be swallowed");
        assert!(foreign.search_terms.contains(&"App: Something".to_string()));
        assert!(
            !foreign.warning && !family.warning,
            "SUPER + 3 is genuinely free for the family now: no false conflict"
        );
    }

    /// Review fix: a member's description match also claims an *exact*
    /// duplicate live bind (same description and combo — e.g. the same
    /// `bind =` line reported twice), so it's absorbed by the family
    /// instead of becoming a foreign row `mark_conflicts` flags as
    /// "conflicting" with the very family it's a copy of.
    #[test]
    fn a_member_s_description_match_also_claims_an_exact_duplicate_live_bind() {
        let live = vec![
            live_bind(64, "1", "", "Workspace: Go to workspace 1"),
            live_bind(64, "1", "", "Workspace: Go to workspace 1"),
        ];
        let rows = reconcile(
            &live,
            &KeybindsFile::default(),
            &family_catalog(),
            no_probe(),
        );
        let family = family_row(&rows);
        assert!(
            !family.warning,
            "the duplicate is absorbed, not left conflicting with the family"
        );
        assert!(
            !rows.main.iter().any(|r| matches!(r.kind, RowKind::Foreign)),
            "no foreign row should be left over for the duplicate"
        );
    }

    /// Review fix: a foreign bind sharing a member's combo but with a
    /// *different* description is still left alone by the duplicate
    /// sweep — it's someone else's shortcut squatting on the same key,
    /// not a copy of the family's own bind.
    #[test]
    fn a_foreign_bind_on_a_member_s_combo_with_a_different_description_is_not_swept_as_a_duplicate()
    {
        let live = vec![
            live_bind(64, "1", "", "Workspace: Go to workspace 1"),
            live_bind(64, "1", "", "App: Something"),
        ];
        let rows = reconcile(
            &live,
            &KeybindsFile::default(),
            &family_catalog(),
            no_probe(),
        );
        let family = family_row(&rows);
        assert!(family.warning, "still a real conflict on SUPER + 1");
        let foreign = rows
            .main
            .iter()
            .find(|r| matches!(r.kind, RowKind::Foreign))
            .expect("a genuinely different bind stays foreign");
        assert!(foreign.warning);
    }

    /// Review fix: a family must never claim a live bind a `disabled[]`
    /// entry already covers — claiming it would hide it from
    /// `reconcile`'s own disabled-row pass, which needs to see it
    /// unclaimed to tell "still reported, not yet turned off" from "gone".
    #[test]
    fn a_disabled_member_combo_still_reported_keeps_its_not_turned_off_row() {
        let mut file = KeybindsFile::default();
        file.disabled.push(DisabledCombo {
            modmask: 64,
            key: "1".to_string(),
            removed: vec![RemovedBind {
                description: "Workspace: Go to workspace 1".to_string(),
                submap: String::new(),
            }],
        });
        let (_, generation) = generate::keybinds_lua(&file, &family_catalog());
        let live = vec![live_bind(64, "1", "", "Workspace: Go to workspace 1")];
        let probe = ProbeInfo {
            generation: Some(&generation),
            failed: &[],
        };
        let rows = reconcile(&live, &file, &family_catalog(), probe);
        let off_row = rows
            .main
            .iter()
            .find(|r| matches!(r.kind, RowKind::Foreign) && r.enabled == Some(false))
            .expect("a disabled foreign row for the member's own combo");
        assert_eq!(
            off_row.subtitle,
            Some(LiveText::key("settings.keybinds.notTurnedOff"))
        );
    }

    /// Review fix: `unclaimed_on_combo` (what turning off a foreign row
    /// records) must include a bind the family claims on that combo,
    /// alongside the genuinely unclaimed one — a family member has no
    /// rebind of its own once the combo is unbound, unlike a pre-bound
    /// catalog action, which stays excluded (`rebind_lines` rebinds it
    /// instead).
    #[test]
    fn unclaimed_on_combo_includes_a_family_claimed_bind_but_not_a_pre_bound_one() {
        let live = vec![
            live_bind(64, "1", "", "Workspace: Go to workspace 1"),
            live_bind(64, "1", "", "App: Something"),
        ];
        let combo = Combo::parse("SUPER + 1").expect("valid combo");
        let removed =
            unclaimed_on_combo(&live, &KeybindsFile::default(), &family_catalog(), &combo);
        assert_eq!(
            removed.len(),
            2,
            "both the family's own bind and the foreign one: {removed:?}"
        );
        assert!(removed
            .iter()
            .any(|r| r.description == "Workspace: Go to workspace 1"));
        assert!(removed.iter().any(|r| r.description == "App: Something"));
    }

    /// A foreign row's turn-off stops another bind exactly when
    /// [`unclaimed_on_combo`] would record one besides its own (a family
    /// member on its combo), or a submap its unbind reaches binds it —
    /// and never the family row's own switchless member. The submap's
    /// bind has no row of its own.
    #[test]
    fn a_foreign_row_stops_others_only_when_its_combo_unbinds_another_bind() {
        let live = vec![
            live_bind(64, "1", "", "Workspace: Go to workspace 1"),
            live_bind(64, "1", "", "App: Something"),
            live_bind(64, "e", "", "App: Code editor"),
            live_bind(64, "e", "resize", "Grow"),
            live_bind(64, "t", "", "App: Terminal"),
        ];
        let rows = reconcile(
            &live,
            &KeybindsFile::default(),
            &family_catalog(),
            no_probe(),
        );
        let stops = |description: &str| {
            rows.main
                .iter()
                .chain(&rows.other)
                .find(|r| r.search_terms.iter().any(|t| t == description))
                .unwrap_or_else(|| panic!("{description}: {rows:?}"))
                .off_stops_others
        };
        assert!(stops("App: Something"), "the family member on SUPER + 1");
        assert!(stops("App: Code editor"), "the resize mode's bind");
        assert!(
            !rows
                .main
                .iter()
                .chain(&rows.other)
                .any(|r| r.search_terms.iter().any(|t| t == "Grow")),
            "a submap bind is no row: {rows:?}"
        );
        assert!(!stops("App: Terminal"), "alone on its keys");
        assert!(
            rows.main
                .iter()
                .filter(|r| matches!(r.kind, RowKind::Family { .. }))
                .all(|r| !r.off_stops_others),
            "{rows:?}"
        );
    }

    /// End to end (review fix): turning off "App: Something" (which shares
    /// SUPER + 1 with family member 1) must also give the family's own
    /// bind its own "off" row — not silently kill it with nothing to show
    /// and no way to turn it back on except by re-enabling the unrelated
    /// foreign bind.
    #[test]
    fn turning_off_a_foreign_bind_sharing_a_family_member_s_combo_gives_that_member_its_own_off_row(
    ) {
        let live = vec![
            live_bind(64, "1", "", "Workspace: Go to workspace 1"),
            live_bind(64, "1", "", "App: Something"),
        ];
        let combo = Combo::parse("SUPER + 1").expect("valid combo");
        let removed =
            unclaimed_on_combo(&live, &KeybindsFile::default(), &family_catalog(), &combo);

        let mut file = KeybindsFile::default();
        file.disabled.push(DisabledCombo {
            modmask: 64,
            key: "1".to_string(),
            removed,
        });
        let (_, generation) = generate::keybinds_lua(&file, &family_catalog());
        let probe = ProbeInfo {
            generation: Some(&generation),
            failed: &[],
        };
        // Not yet reflected in the live session (Hyprland hasn't reloaded
        // yet): both binds are still reported.
        let rows = reconcile(&live, &file, &family_catalog(), probe);
        let off_rows: Vec<&Row> = rows
            .main
            .iter()
            .filter(|r| matches!(r.kind, RowKind::Foreign) && r.enabled == Some(false))
            .collect();
        assert_eq!(
            off_rows.len(),
            2,
            "both the family's own bind and the foreign one get an off row: {off_rows:?}"
        );
        assert!(off_rows.iter().any(|r| r
            .search_terms
            .contains(&"Workspace: Go to workspace 1".to_string())));
        assert!(off_rows
            .iter()
            .any(|r| r.search_terms.contains(&"App: Something".to_string())));
        let family = family_row(&rows);
        assert!(
            !family.warning,
            "member 1's bind is off, not a live conflict any more"
        );
    }

    /// The family claims its live binds: a bind
    /// matching a member's *expanded description* claims it even when its
    /// combo differs (a hand-edited config using a different key)...
    #[test]
    fn a_live_bind_matching_by_expanded_description_is_claimed() {
        let live = vec![live_bind(64, "kp_1", "", "Workspace: Go to workspace 1")];
        let rows = reconcile(
            &live,
            &KeybindsFile::default(),
            &family_catalog(),
            no_probe(),
        );
        assert!(
            rows.main
                .iter()
                .all(|r| !matches!(r.kind, RowKind::Foreign)),
            "claimed by description, not by combo: no separate foreign row"
        );
    }

    /// ...and a bind matching a member's *combo* claims it even when its
    /// description is something else entirely (renamed by hand).
    #[test]
    fn a_live_bind_matching_by_combo_alone_is_claimed() {
        let live = vec![live_bind(64, "1", "", "Renamed by hand")];
        let rows = reconcile(
            &live,
            &KeybindsFile::default(),
            &family_catalog(),
            no_probe(),
        );
        assert!(
            rows.main
                .iter()
                .all(|r| !matches!(r.kind, RowKind::Foreign)),
            "claimed by combo, not by description: no separate foreign row"
        );
    }

    /// A live bind matching *neither* a member's combo nor its expanded
    /// description is left unclaimed — an ordinary foreign row.
    #[test]
    fn a_live_bind_matching_no_member_stays_foreign() {
        let live = vec![live_bind(64, "e", "", "App: Code editor")];
        let rows = reconcile(
            &live,
            &KeybindsFile::default(),
            &family_catalog(),
            no_probe(),
        );
        assert!(rows.main.iter().any(|r| matches!(r.kind, RowKind::Foreign)));
    }
}
