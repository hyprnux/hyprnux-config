//! `hyprnux-hyprland-settings check-shortcuts`: `shortcuts.d` catalog
//! consistency, modeled on `i18n::checker`'s `--check-locales`. Reads every
//! catalog with the exact parser the app itself uses
//! ([`catalog::parse_catalog`]) — never a copy of it — so this reports
//! precisely what the app would otherwise silently drop, plus the
//! cross-catalog problems no single file's parse can see on its own.
//!
//! Errors (exit code 1):
//! - `invalid-json`: a `*.json` file that isn't valid JSON, or can't be read;
//! - `dispatch-arity`: an action with none, or more than one, of
//!   `global`/`dispatch`/`app`;
//! - `unknown-dispatch-fn`: a `dispatch.fn` outside `catalog::is_allowed_fn`;
//! - `unknown-flag` / `duplicate-flag`: a `flags` entry outside the 13
//!   booleans `catalog`'s own `ALLOWED_FLAGS` reads Hyprland for, or repeated;
//! - `unknown-app-role`: an `app` outside the fixed role list;
//! - `prebound-without-description` / `prebound-with-kind`: an action's
//!   `"prebound": true` with no `description`, or alongside a `kind`;
//! - `duplicate-action-id`: two actions sharing an `id` within one source;
//! - `duplicate-source`: two files of one discovery tier
//!   (`manifest::loader::Tier`) declaring the same `source` (only the
//!   first found actually loads — see `catalog::discover`);
//! - `duplicate-combo`: a default combo bound by two actions, across every
//!   loaded source — compared the same way `combo::Combo`'s own equality
//!   does (case-insensitive key, same modmask), so `SUPER + Q` and
//!   `super+q` collide;
//! - `invalid-combo`: a default combo (an action's, or a family member's)
//!   [`combo::Combo::parse`] rejects;
//! - `invalid-category`: a pre-bound action's or a family's own description
//!   prefix isn't one some discovered
//!   page's `groups` declares;
//! - `family-bad-template`: a family's `description` doesn't contain
//!   exactly one `{n}`;
//! - `family-mixed-modifiers`: two of a family's `members` don't share the
//!   same modifiers;
//! - `family-duplicate-member`: two of a family's `members` repeat the
//!   same `n`;
//! - `family-too-few-members`: a family has fewer than two `members`;
//! - `family-not-editable`: a family declares `"editable": true`, which
//!   isn't supported yet;
//! - `duplicate-family-id`: a family id repeats within its source, or
//!   equals one of that source's own action ids — the same-file
//!   half of this is also caught by the app itself, at load time;
//! - `family-malformed`: a `families[]` entry doesn't match the expected
//!   shape at all (missing field, wrong JSON type) — dropped on its own,
//!   same as any other bad family;
//! - `duplicate-combo` (extended): also a family member's combo,
//!   against every action default and every other family's members;
//! - `layout-dependent-name`: a default combo or family member
//!   names a digit or punctuation key by its US name (`SUPER + slash`,
//!   `SUPER + 1`, `keyboard::labels::US_NAMES`). Hyprland matches a name
//!   at level 1 of the layout, so it never fires where that character
//!   needs Shift (AZERTY): bind it as `code:NN`.
//!
//! Warnings (reported, exit code 0):
//! - `shadowed-source`: a source an earlier tier also declares.

use std::collections::{HashMap, HashSet};
use std::fmt;
use std::path::{Path, PathBuf};

use super::catalog::{self, Catalog, ProblemKind};
use super::combo::Combo;
use super::rows::category_from_description;
use crate::files::{Tier, TieredRoot, Visited};
use serde_json::Value;

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum IssueKind {
    InvalidJson,
    DispatchArity,
    UnknownDispatchFn,
    UnknownFlag,
    DuplicateFlag,
    UnknownAppRole,
    DuplicateActionId,
    DuplicateSource,
    /// A `source` a file of an earlier tier also declares, so this file
    /// is ignored: an installed package next to the dev tree. A warning,
    /// unlike [`Self::DuplicateSource`].
    ShadowedSource,
    DuplicateCombo,
    InvalidCombo,
    InvalidCategory,
    /// A family's `description` doesn't
    /// contain exactly one `{n}`.
    FamilyBadTemplate,
    /// A family's `members` don't all share the same modifiers.
    FamilyMixedModifiers,
    /// Two of a family's `members` repeat the same `n`.
    FamilyDuplicateMember,
    /// A family has fewer than two `members`.
    FamilyTooFewMembers,
    /// A family declares `"editable": true`.
    FamilyNotEditable,
    /// A family id repeats within its source, or equals one of
    /// that source's own action ids.
    DuplicateFamilyId,
    /// A `families[]` entry doesn't match the expected shape at all (a
    /// missing field, or one of the wrong JSON type) — dropped on its own,
    /// same as any other malformed family, rather than failing the whole
    /// file.
    FamilyMalformed,
    /// A default combo or family member names a layout-dependent
    /// key by its US name (or an xkb alias of it); it should be `code:NN`.
    /// An error: such a shortcut never fires where the character needs
    /// Shift (AZERTY).
    LayoutDependentName,
    /// `"prebound": true` on an action with no `description`.
    PreboundWithoutDescription,
    /// `"prebound": true` on an action with a `kind`.
    PreboundWithKind,
}

impl IssueKind {
    pub fn slug(self) -> &'static str {
        match self {
            Self::InvalidJson => "invalid-json",
            Self::DispatchArity => "dispatch-arity",
            Self::UnknownDispatchFn => "unknown-dispatch-fn",
            Self::UnknownFlag => "unknown-flag",
            Self::DuplicateFlag => "duplicate-flag",
            Self::UnknownAppRole => "unknown-app-role",
            Self::DuplicateActionId => "duplicate-action-id",
            Self::DuplicateSource => "duplicate-source",
            Self::ShadowedSource => "shadowed-source",
            Self::DuplicateCombo => "duplicate-combo",
            Self::InvalidCombo => "invalid-combo",
            Self::InvalidCategory => "invalid-category",
            Self::FamilyBadTemplate => "family-bad-template",
            Self::FamilyMixedModifiers => "family-mixed-modifiers",
            Self::FamilyDuplicateMember => "family-duplicate-member",
            Self::FamilyTooFewMembers => "family-too-few-members",
            Self::FamilyNotEditable => "family-not-editable",
            Self::DuplicateFamilyId => "duplicate-family-id",
            Self::FamilyMalformed => "family-malformed",
            Self::LayoutDependentName => "layout-dependent-name",
            Self::PreboundWithoutDescription => "prebound-without-description",
            Self::PreboundWithKind => "prebound-with-kind",
        }
    }

    pub fn is_error(self) -> bool {
        !matches!(self, Self::ShadowedSource)
    }
}

#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord)]
pub struct Issue {
    pub kind: IssueKind,
    /// The file (or, for a cross-file problem, the file the second/losing
    /// side of it lives in) concerned.
    pub location: String,
    pub message: String,
}

/// The outcome of a check, printable as the `check-shortcuts` report.
#[derive(Debug, Default)]
pub struct Report {
    pub issues: Vec<Issue>,
    pub files: usize,
    /// Sources actually loaded (after `duplicate-source` drops).
    pub sources: usize,
    pub actions: usize,
    /// A dropped or missing family used to be invisible in the summary
    /// line (only `actions` was counted) — review fix.
    pub families: usize,
}

impl Report {
    pub fn errors(&self) -> impl Iterator<Item = &Issue> {
        self.issues.iter().filter(|i| i.kind.is_error())
    }

    pub fn warnings(&self) -> impl Iterator<Item = &Issue> {
        self.issues.iter().filter(|i| !i.kind.is_error())
    }

    pub fn has_errors(&self) -> bool {
        self.errors().next().is_some()
    }

    fn push(&mut self, kind: IssueKind, location: impl Into<String>, message: impl Into<String>) {
        self.issues.push(Issue {
            kind,
            location: location.into(),
            message: message.into(),
        });
    }
}

impl fmt::Display for Report {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        writeln!(f, "hyprnux-hyprland-settings shortcuts check")?;
        writeln!(
            f,
            "  {} catalog files, {} sources, {} actions, {} families",
            self.files, self.sources, self.actions, self.families
        )?;
        for (title, issues) in [
            ("Errors", self.errors().collect::<Vec<_>>()),
            ("Warnings", self.warnings().collect::<Vec<_>>()),
        ] {
            if issues.is_empty() {
                continue;
            }
            writeln!(f, "\n{title} ({})", issues.len())?;
            for issue in issues {
                writeln!(
                    f,
                    "  {:<20} {}\n  {:<20} at {}",
                    issue.kind.slug(),
                    issue.message,
                    "",
                    issue.location
                )?;
            }
        }
        let errors = self.errors().count();
        let warnings = self.warnings().count();
        writeln!(
            f,
            "\n{}: {errors} error{}, {warnings} warning{}",
            if errors == 0 { "OK" } else { "FAILED" },
            if errors == 1 { "" } else { "s" },
            if warnings == 1 { "" } else { "s" },
        )
    }
}

/// Checks every `*.json` catalog under `roots`, recursively — with the same
/// parser [`catalog::discover`] itself uses, so this reports exactly what
/// the app would load (and what it would silently drop instead, as
/// errors). `page_roots` is where `invalid-category` reads its
/// declared category list from — the Settings page folders the caller
/// names (`--pages`), not a hardcoded search, so a QA run's variant pages
/// (or a hermetic test's empty list) are what this actually checks
/// against, not whatever pages happen to be installed on the machine
/// running it. The command passes its tiers ([`check_tiered`]); this
/// one is for the tests.
#[cfg(test)]
pub fn check(roots: &[PathBuf], page_roots: &[PathBuf]) -> Report {
    check_tiered(
        &crate::files::in_tier(roots.to_vec(), Tier::Dev),
        page_roots,
    )
}

/// [`check`] over roots that know their [`Tier`]: the same source declared
/// in two tiers is expected shadowing (a warning), in one tier a bug.
pub fn check_tiered(roots: &[TieredRoot], page_roots: &[PathBuf]) -> Report {
    check_against(roots, &declared_categories(&read_pages(page_roots)))
}

/// [`check_tiered`] against `categories`, the ones its pages declare.
fn check_against(roots: &[TieredRoot], categories: &HashSet<String>) -> Report {
    let mut report = Report::default();
    let mut files: Vec<(PathBuf, Catalog)> = Vec::new();
    let mut tiers: Vec<Tier> = Vec::new();
    for (root, tier) in roots {
        if root.is_dir() {
            let mut visited = Visited::from_root(root);
            walk(root, &mut visited, &mut report, &mut files);
            tiers.resize(files.len(), *tier);
        }
    }
    report.files = files.len();

    // Two sources with the same name: every one after the first (in
    // discovery order, the same order `catalog::discover` walks and dedups
    // by) is an error — only the first actually loads.
    let mut by_source: HashMap<&str, (&Path, Tier)> = HashMap::new();
    let mut loaded: Vec<(&Path, &Catalog)> = Vec::new();
    for ((path, catalog), tier) in files.iter().zip(&tiers) {
        match by_source.get(catalog.source.as_str()) {
            Some((first, first_tier)) if first_tier == tier => report.push(
                IssueKind::DuplicateSource,
                display_path(path),
                format!(
                    "source {:?} is already defined in {} (only the first one found loads)",
                    catalog.source,
                    display_path(first)
                ),
            ),
            Some((first, _)) => report.push(
                IssueKind::ShadowedSource,
                display_path(path),
                format!(
                    "source {:?} is overridden by {}, which loads first (this file is ignored)",
                    catalog.source,
                    display_path(first)
                ),
            ),
            None => {
                by_source.insert(catalog.source.as_str(), (path.as_path(), *tier));
                loaded.push((path.as_path(), catalog));
            }
        }
    }

    for (path, catalog) in &loaded {
        report.sources += 1;
        report.actions += catalog.actions.len();
        report.families += catalog.families.len();
        check_duplicate_ids(path, catalog, &mut report);
        check_family_ids(path, catalog, &mut report);
    }
    check_duplicate_combos(&loaded, &mut report);
    check_layout_dependent_names(&loaded, &mut report);
    check_categories(&loaded, categories, &mut report);

    report.issues.sort();
    report.issues.dedup();
    report
}

/// Every folder is entered once per root ([`Visited`]): a folder symlink is
/// followed, but a symlink loop ends where it comes back to a folder
/// already walked.
fn walk(
    dir: &Path,
    visited: &mut Visited,
    report: &mut Report,
    files: &mut Vec<(PathBuf, Catalog)>,
) {
    for path in crate::files::sorted_entries(dir) {
        if path.is_dir() {
            // Same skip as `catalog::walk`/`manifest::loader::walk`: a
            // `locales/` folder holds translation files, never catalogs.
            if path.file_name().and_then(|n| n.to_str()) == Some(crate::files::LOCALES_DIR) {
                continue;
            }
            if visited.first_visit(&path) {
                walk(&path, visited, report, files);
            }
            continue;
        }
        if path.extension().and_then(|s| s.to_str()) != Some("json") {
            continue;
        }
        let text = match std::fs::read_to_string(&path) {
            Ok(text) => text,
            Err(e) => {
                report.push(IssueKind::InvalidJson, display_path(&path), e.to_string());
                continue;
            }
        };
        match catalog::parse_catalog(&path, &text) {
            Ok((catalog, problems)) => {
                for problem in problems {
                    report.push(
                        problem_kind(problem.kind),
                        display_path(&path),
                        problem.message,
                    );
                }
                files.push((path, catalog));
            }
            Err(e) => report.push(IssueKind::InvalidJson, display_path(&path), e),
        }
    }
}

fn problem_kind(kind: ProblemKind) -> IssueKind {
    match kind {
        ProblemKind::DispatchArity => IssueKind::DispatchArity,
        ProblemKind::UnknownDispatchFn => IssueKind::UnknownDispatchFn,
        ProblemKind::UnknownAppRole => IssueKind::UnknownAppRole,
        ProblemKind::UnknownFlag => IssueKind::UnknownFlag,
        ProblemKind::DuplicateFlag => IssueKind::DuplicateFlag,
        ProblemKind::FamilyBadTemplate => IssueKind::FamilyBadTemplate,
        ProblemKind::FamilyMixedModifiers => IssueKind::FamilyMixedModifiers,
        ProblemKind::FamilyDuplicateMember => IssueKind::FamilyDuplicateMember,
        ProblemKind::FamilyTooFewMembers => IssueKind::FamilyTooFewMembers,
        // A family member's combo failing to parse is the same problem as
        // an action default failing to (`check_duplicate_combos`'s own
        // `InvalidCombo` push below) — one issue kind for "a combo string
        // doesn't parse", regardless of which field it came from.
        ProblemKind::FamilyInvalidCombo => IssueKind::InvalidCombo,
        ProblemKind::FamilyNotEditable => IssueKind::FamilyNotEditable,
        ProblemKind::FamilyMalformed => IssueKind::FamilyMalformed,
        // The same-file half of a family id's uniqueness — `parse_catalog`
        // now catches this itself (in-app, not just this check), reusing
        // this exact issue kind: `check_family_ids` below still owns the
        // cross-source half, and both are "a family id collides" to a
        // reader of the report.
        ProblemKind::DuplicateFamilyId => IssueKind::DuplicateFamilyId,
        ProblemKind::PreboundWithoutDescription => IssueKind::PreboundWithoutDescription,
        ProblemKind::PreboundWithKind => IssueKind::PreboundWithKind,
    }
}

fn check_duplicate_ids(path: &Path, catalog: &Catalog, report: &mut Report) {
    let mut seen = std::collections::HashSet::new();
    for action in &catalog.actions {
        if !seen.insert(action.id.as_str()) {
            report.push(
                IssueKind::DuplicateActionId,
                display_path(path),
                format!(
                    "source {:?} defines action id {:?} twice",
                    catalog.source, action.id
                ),
            );
        }
    }
}

/// A family id is unique within its
/// source, and never equal to one of that source's own action ids.
fn check_family_ids(path: &Path, catalog: &Catalog, report: &mut Report) {
    let action_ids: HashSet<&str> = catalog.actions.iter().map(|a| a.id.as_str()).collect();
    let mut seen = HashSet::new();
    for family in &catalog.families {
        if action_ids.contains(family.id.as_str()) {
            report.push(
                IssueKind::DuplicateFamilyId,
                display_path(path),
                format!(
                    "source {:?} has a family id {:?} that's also one of its own action ids",
                    catalog.source, family.id
                ),
            );
        }
        if !seen.insert(family.id.as_str()) {
            report.push(
                IssueKind::DuplicateFamilyId,
                display_path(path),
                format!(
                    "source {:?} defines family id {:?} twice",
                    catalog.source, family.id
                ),
            );
        }
    }
}

/// A default combo bound by two actions across every loaded source —
/// compared with `combo::Combo`'s own equality (case-insensitive key, same
/// modmask), so an alias spelling still collides where it means the same
/// bind. A default that doesn't parse at all is its own error. The same
/// check extends to a family's own member combos:
/// none may repeat a default (of any action) or another family's member,
/// across every loaded source — the exact same `seen` map, so a family and
/// an ordinary action collide with each other too.
fn check_duplicate_combos(loaded: &[(&Path, &Catalog)], report: &mut Report) {
    let mut seen: HashMap<(u32, String), (String, String)> = HashMap::new();
    for (path, catalog) in loaded {
        for action in &catalog.actions {
            for default in &action.defaults {
                let owner = format!("{}:{}", catalog.source, action.id);
                match Combo::parse(default) {
                    Err(_) => report.push(
                        IssueKind::InvalidCombo,
                        display_path(path),
                        format!("{owner}'s default {default:?} doesn't parse as a bind combo"),
                    ),
                    Ok(combo) => {
                        let key = (combo.modmask, combo.key.to_lowercase());
                        match seen.get(&key) {
                            Some((first_owner, first_default)) => report.push(
                                IssueKind::DuplicateCombo,
                                display_path(path),
                                format!(
                                    "default {default:?} is already bound by {first_owner} \
                                     (as {first_default:?}); also bound by {owner}"
                                ),
                            ),
                            None => {
                                seen.insert(key, (owner, default.clone()));
                            }
                        }
                    }
                }
            }
        }
        for family in &catalog.families {
            for member in &family.members {
                // A loaded `Family`'s own members always parse
                // (`catalog::parse_family` already dropped anything that
                // doesn't, as `FamilyInvalidCombo`) — nothing further to
                // report here beyond the cross-catalog duplicate itself.
                let Ok(combo) = Combo::parse(&member.combo) else {
                    continue;
                };
                let owner = format!("{}:{} (member n = {})", catalog.source, family.id, member.n);
                let key = (combo.modmask, combo.key.to_lowercase());
                match seen.get(&key) {
                    Some((first_owner, first_combo)) => report.push(
                        IssueKind::DuplicateCombo,
                        display_path(path),
                        format!(
                            "{owner}'s combo {:?} is already bound by {first_owner} \
                             (as {first_combo:?})",
                            member.combo
                        ),
                    ),
                    None => {
                        seen.insert(key, (owner, member.combo.clone()));
                    }
                }
            }
        }
    }
}

/// Every default combo and family member that names a
/// layout-dependent key by its US name (`layout-dependent-name`). A combo
/// that doesn't parse is `invalid-combo`'s, not this.
fn check_layout_dependent_names(loaded: &[(&Path, &Catalog)], report: &mut Report) {
    for (path, catalog) in loaded {
        let defaults = catalog.actions.iter().flat_map(|action| {
            action
                .defaults
                .iter()
                .map(move |text| (format!("{}:{}", catalog.source, action.id), text))
        });
        let members = catalog.families.iter().flat_map(|family| {
            family.members.iter().map(move |member| {
                (
                    format!("{}:{} (member n = {})", catalog.source, family.id, member.n),
                    &member.combo,
                )
            })
        });
        for (owner, text) in defaults.chain(members) {
            let Ok(combo) = Combo::parse(text) else {
                continue;
            };
            if let Some(code) = crate::names::us_name_code(&combo.key) {
                report.push(
                    IssueKind::LayoutDependentName,
                    display_path(path),
                    format!(
                        "{owner}'s combo {text:?} names a key that moves with the keyboard \
                         layout; bind it by position: {:?}",
                        Combo::new(combo.modmask, format!("code:{code}")).canonical_text()
                    ),
                );
            }
        }
    }
}

/// Every Settings page (`*.json`) under `roots`, recursively, as raw JSON:
/// this utility has no page loader, and [`declared_categories`] only
/// needs each page's `sections[].controls`. A file that isn't JSON, and a
/// `locales/` folder, are skipped: Settings reports those itself.
fn read_pages(roots: &[PathBuf]) -> Vec<Value> {
    let mut pages = Vec::new();
    for root in roots {
        if root.is_dir() {
            let mut visited = Visited::from_root(root);
            walk_pages(root, &mut visited, &mut pages);
        }
    }
    pages
}

fn walk_pages(dir: &Path, visited: &mut Visited, pages: &mut Vec<Value>) {
    for path in crate::files::sorted_entries(dir) {
        if path.is_dir() {
            if path.file_name().and_then(|n| n.to_str()) != Some(crate::files::LOCALES_DIR)
                && visited.first_visit(&path)
            {
                walk_pages(&path, visited, pages);
            }
            continue;
        }
        if path.extension().and_then(|s| s.to_str()) != Some("json") {
            continue;
        }
        if let Some(page) = std::fs::read_to_string(&path)
            .ok()
            .and_then(|text| serde_json::from_str(&text).ok())
        {
            pages.push(page);
        }
    }
}

/// The items of the array `value[key]`, none when it is missing or not an
/// array.
fn items<'a>(value: &'a Value, key: &str) -> impl Iterator<Item = &'a Value> {
    value
        .get(key)
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
}

/// Every category some page's `keybinds`-sourced live
/// list declares (`groups[].where.category`) — the single place the
/// category list lives, never duplicated in this checker. Walks every
/// control recursively (a `group` control's own children included) since a
/// live list can sit anywhere a page nests one.
fn declared_categories(pages: &[Value]) -> HashSet<String> {
    let mut categories = HashSet::new();
    for page in pages {
        for section in items(page, "sections") {
            for control in items(section, "controls") {
                collect_categories(control, &mut categories);
            }
        }
    }
    categories
}

fn collect_categories(control: &Value, out: &mut HashSet<String>) {
    if control.get("source").and_then(Value::as_str) == Some("keybinds") {
        for group in items(control, "groups") {
            if let Some(category) = group
                .get("where")
                .and_then(|where_| where_.get("category"))
                .and_then(Value::as_str)
            {
                out.insert(category.to_string());
            }
        }
    }
    for child in items(control, "controls") {
        collect_categories(child, out);
    }
}

/// `invalid-category`: every pre-bound action's category
/// (its description's own prefix, [`category_from_description`]) must be
/// one `categories` names — skipped entirely while `categories` is empty
/// (no manifest anywhere declares a category group yet: this rule ships
/// ahead of the page that will), so there's
/// nothing yet to catch a typo against.
/// `categories`, sorted and joined for the "expected one of: …" message —
/// computed once per [`check_categories`] call (review fix: it used to be
/// rebuilt inline, identically, at each of that function's two report
/// sites).
fn known_categories_join(categories: &HashSet<String>) -> String {
    let mut known: Vec<&str> = categories.iter().map(String::as_str).collect();
    known.sort_unstable();
    known.join(", ")
}

fn check_categories(
    loaded: &[(&Path, &Catalog)],
    categories: &HashSet<String>,
    report: &mut Report,
) {
    if categories.is_empty() {
        return;
    }
    let known = known_categories_join(categories);
    for (path, catalog) in loaded {
        for action in &catalog.actions {
            if !action.is_pre_bound() {
                continue;
            }
            let Some(description) = &action.description else {
                continue;
            };
            let Some(category) = category_from_description(description) else {
                continue;
            };
            if !categories.contains(&category) {
                report.push(
                    IssueKind::InvalidCategory,
                    display_path(path),
                    format!(
                        "{}:{}'s description {description:?} has category {category:?}, which no \
                         page's \"groups\" declares (expected one of: {known})",
                        catalog.source, action.id,
                    ),
                );
            }
        }
        // The same "invalid-category"
        // check, on a family's own description template.
        for family in &catalog.families {
            let Some(category) = category_from_description(&family.description) else {
                continue;
            };
            if !categories.contains(&category) {
                report.push(
                    IssueKind::InvalidCategory,
                    display_path(path),
                    format!(
                        "{}'s family {:?} description {:?} has category {category:?}, which no \
                         page's \"groups\" declares (expected one of: {known})",
                        catalog.source, family.id, family.description,
                    ),
                );
            }
        }
    }
}

fn display_path(path: &Path) -> String {
    std::env::current_dir()
        .ok()
        .and_then(|cwd| path.strip_prefix(cwd).ok().map(Path::to_path_buf))
        .unwrap_or_else(|| path.to_path_buf())
        .display()
        .to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn write(dir: &tempfile::TempDir, name: &str, content: &str) {
        std::fs::write(dir.path().join(name), content).unwrap();
    }

    #[test]
    fn a_clean_dir_has_no_errors() {
        let dir = crate::testing::test_dir("check-shortcuts-clean");
        write(
            &dir,
            "a.json",
            r#"{"source": "a", "actions": [
                {"id": "x", "label": "X", "global": "g", "defaults": ["SUPER + X"],
                 "description": "App: X"}
            ]}"#,
        );
        let report = check(&[dir.path().to_path_buf()], &[]);
        assert!(!report.has_errors(), "{report}");
        assert_eq!(report.files, 1);
        assert_eq!(report.sources, 1);
        assert_eq!(report.actions, 1);
    }

    /// `invalid-category` must read its
    /// declared category list from the page roots `check` is actually
    /// given — `--pages`' variant pages, not whatever happens to be
    /// installed on the machine running the check. With no page root at
    /// all (the hermetic default every other test here uses), the unknown
    /// prefix "Windw:" is silently skipped (categories empty: the rule has
    /// nothing to check against yet); handed a root whose page declares
    /// "window", the same catalog now fails.
    #[test]
    fn invalid_category_reads_its_list_from_the_given_page_roots_not_a_hardcoded_search() {
        let dir = crate::testing::test_dir("check-shortcuts-category-roots");
        write(
            &dir,
            "a.json",
            r#"{"source": "a", "actions": [
                {"id": "x", "label": "X", "global": "g", "defaults": ["SUPER + X"],
                 "description": "Windw: Close"}
            ]}"#,
        );
        let no_manifests = check(&[dir.path().to_path_buf()], &[]);
        assert!(
            !no_manifests.has_errors(),
            "no declared category anywhere: the rule has nothing to check against"
        );

        let settings_dir = crate::testing::test_dir("check-shortcuts-category-settings");
        write(
            &settings_dir,
            "page.json",
            r#"{
                "id": "shortcuts-test", "name": "Shortcuts", "icon": "gear",
                "category": "system", "order": 0,
                "sections": [{"title": "S", "controls": [
                    {"type": "list", "source": "keybinds", "key": "shortcuts", "label": "L",
                     "groups": [{"id": "window", "title": "Windows",
                                 "where": {"category": "window"}}]}
                ]}]
            }"#,
        );
        let with_manifest = check(
            &[dir.path().to_path_buf()],
            &[settings_dir.path().to_path_buf()],
        );
        assert_eq!(
            with_manifest
                .issues
                .iter()
                .map(|i| i.kind)
                .collect::<Vec<_>>(),
            vec![IssueKind::InvalidCategory],
            "{with_manifest}"
        );
    }

    #[test]
    fn invalid_json_is_an_error() {
        let dir = crate::testing::test_dir("check-shortcuts-invalid-json");
        write(&dir, "a.json", "{not json");
        let report = check(&[dir.path().to_path_buf()], &[]);
        assert_eq!(
            report.issues.iter().map(|i| i.kind).collect::<Vec<_>>(),
            vec![IssueKind::InvalidJson]
        );
    }

    #[test]
    fn dispatch_arity_errors_are_reported() {
        let dir = crate::testing::test_dir("check-shortcuts-arity");
        write(
            &dir,
            "a.json",
            r#"{"source": "a", "actions": [
                {"id": "bad", "label": "Bad"}
            ]}"#,
        );
        let report = check(&[dir.path().to_path_buf()], &[]);
        assert_eq!(
            report.issues.iter().map(|i| i.kind).collect::<Vec<_>>(),
            vec![IssueKind::DispatchArity]
        );
    }

    #[test]
    fn an_unknown_dispatch_fn_is_an_error() {
        let dir = crate::testing::test_dir("check-shortcuts-fn");
        write(
            &dir,
            "a.json",
            r#"{"source": "a", "actions": [
                {"id": "bad", "label": "Bad", "dispatch": {"fn": "totally_unknown_thing"}}
            ]}"#,
        );
        let report = check(&[dir.path().to_path_buf()], &[]);
        assert_eq!(
            report.issues.iter().map(|i| i.kind).collect::<Vec<_>>(),
            vec![IssueKind::UnknownDispatchFn]
        );
    }

    #[test]
    fn an_unknown_or_duplicate_flag_is_an_error() {
        let dir = crate::testing::test_dir("check-shortcuts-flags");
        write(
            &dir,
            "a.json",
            r#"{"source": "a", "actions": [
                {"id": "unknown", "label": "U", "global": "g", "flags": ["not_a_flag"]},
                {"id": "dup", "label": "D", "global": "g", "flags": ["locked", "locked"]}
            ]}"#,
        );
        let report = check(&[dir.path().to_path_buf()], &[]);
        let kinds: Vec<IssueKind> = report.issues.iter().map(|i| i.kind).collect();
        assert!(kinds.contains(&IssueKind::UnknownFlag), "{report}");
        assert!(kinds.contains(&IssueKind::DuplicateFlag), "{report}");
    }

    #[test]
    fn an_unknown_app_role_is_an_error() {
        let dir = crate::testing::test_dir("check-shortcuts-app-role");
        write(
            &dir,
            "a.json",
            r#"{"source": "a", "actions": [
                {"id": "bad", "label": "Bad", "app": "not_a_real_role"}
            ]}"#,
        );
        let report = check(&[dir.path().to_path_buf()], &[]);
        assert_eq!(
            report.issues.iter().map(|i| i.kind).collect::<Vec<_>>(),
            vec![IssueKind::UnknownAppRole]
        );
    }

    #[test]
    fn a_duplicate_action_id_within_one_source_is_an_error() {
        let dir = crate::testing::test_dir("check-shortcuts-dup-id");
        write(
            &dir,
            "a.json",
            r#"{"source": "a", "actions": [
                {"id": "x", "label": "X1", "global": "g1"},
                {"id": "x", "label": "X2", "global": "g2"}
            ]}"#,
        );
        let report = check(&[dir.path().to_path_buf()], &[]);
        assert_eq!(
            report.issues.iter().map(|i| i.kind).collect::<Vec<_>>(),
            vec![IssueKind::DuplicateActionId]
        );
    }

    #[test]
    fn two_sources_with_the_same_name_is_an_error() {
        let dir = crate::testing::test_dir("check-shortcuts-dup-source");
        write(&dir, "a.json", r#"{"source": "dup", "actions": []}"#);
        write(&dir, "b.json", r#"{"source": "dup", "actions": []}"#);
        let report = check(&[dir.path().to_path_buf()], &[]);
        assert_eq!(
            report.issues.iter().map(|i| i.kind).collect::<Vec<_>>(),
            vec![IssueKind::DuplicateSource]
        );
        // Only the first (in sorted-entries order, so "a.json") is loaded.
        assert_eq!(report.sources, 1);
    }

    #[test]
    fn a_default_combo_repeated_across_sources_is_an_error() {
        let dir = crate::testing::test_dir("check-shortcuts-dup-combo");
        write(
            &dir,
            "a.json",
            r#"{"source": "a", "actions": [
                {"id": "x", "label": "X", "global": "g", "defaults": ["SUPER + Q"],
                 "description": "App: X"}
            ]}"#,
        );
        write(
            &dir,
            "b.json",
            r#"{"source": "b", "actions": [
                {"id": "y", "label": "Y", "global": "g", "defaults": ["super+q"],
                 "description": "App: Y"}
            ]}"#,
        );
        let report = check(&[dir.path().to_path_buf()], &[]);
        assert_eq!(
            report.issues.iter().map(|i| i.kind).collect::<Vec<_>>(),
            vec![IssueKind::DuplicateCombo]
        );
        assert!(
            report.issues[0].message.contains("a:x") && report.issues[0].message.contains("b:y"),
            "{}",
            report.issues[0].message
        );
    }

    #[test]
    fn a_default_combo_that_does_not_parse_is_an_error() {
        let dir = crate::testing::test_dir("check-shortcuts-invalid-combo");
        write(
            &dir,
            "a.json",
            r#"{"source": "a", "actions": [
                {"id": "x", "label": "X", "global": "g", "defaults": ["SUPER +"],
                 "description": "App: X"}
            ]}"#,
        );
        let report = check(&[dir.path().to_path_buf()], &[]);
        assert_eq!(
            report.issues.iter().map(|i| i.kind).collect::<Vec<_>>(),
            vec![IssueKind::InvalidCombo]
        );
    }

    /// A US key name for a digit or punctuation key is flagged
    /// (a warning), `code:NN` and the keypad pass, and a family member is
    /// checked like a default.
    #[test]
    fn a_layout_dependent_key_name_is_flagged() {
        let dir = crate::testing::test_dir("check-shortcuts-layout-names");
        write(
            &dir,
            "a.json",
            r#"{"source": "a", "actions": [
                {"id": "slash", "label": "X", "global": "g", "defaults": ["SUPER + slash"],
                 "description": "App: X"},
                {"id": "one", "label": "X", "global": "g", "defaults": ["SUPER + 1"],
                 "description": "App: X"},
                {"id": "period", "label": "X", "global": "g", "defaults": ["SUPER + Period"],
                 "description": "App: X"},
                {"id": "code", "label": "X", "global": "g", "defaults": ["SUPER + code:61"],
                 "description": "App: X"},
                {"id": "keypad", "label": "X", "global": "g", "defaults": ["SUPER + KP_1"],
                 "description": "App: X"},
                {"id": "letter", "label": "X", "global": "g", "defaults": ["SUPER + M"],
                 "description": "App: X"}
            ], "families": [
                {"id": "ws", "label": "$L", "description": "App: Go to {n}",
                 "members": [{"n": 1, "combo": "SUPER + ALT + 1"},
                             {"n": 2, "combo": "SUPER + ALT + code:11"}]}
            ]}"#,
        );
        let report = check(&[dir.path().to_path_buf()], &[]);
        let flagged: Vec<&str> = report
            .issues
            .iter()
            .filter(|i| i.kind == IssueKind::LayoutDependentName)
            .map(|i| i.message.as_str())
            .collect();
        assert_eq!(flagged.len(), 4, "{report}");
        assert!(flagged
            .iter()
            .any(|m| m.contains("a:slash") && m.contains("\"SUPER + code:61\"")));
        assert!(flagged
            .iter()
            .any(|m| m.contains("a:one") && m.contains("\"SUPER + code:10\"")));
        assert!(flagged.iter().any(|m| m.contains("a:period")));
        assert!(flagged
            .iter()
            .any(|m| m.contains("a:ws (member n = 1)") && m.contains("code:10")));
        assert!(IssueKind::LayoutDependentName.is_error());
    }

    /// The checkout's `shortcuts.d` catalogs against its `settings.d` pages,
    /// in this package, the folders beside it, `packages/*` and the component
    /// repositories (the source trees only — never the
    /// installed or the user's own folders, which would make this test
    /// depend on whatever's on the machine it runs on).
    #[test]
    fn the_real_repo_catalogs_have_no_errors() {
        let report = check(
            &crate::testing::dev_trees("shortcuts.d"),
            &crate::testing::dev_trees("settings.d"),
        );
        assert!(!report.has_errors(), "{report}");
        assert!(report.files > 0, "{report}");
    }

    fn tiered(dirs: [(&tempfile::TempDir, Tier); 2]) -> Report {
        for (dir, _) in &dirs {
            write(dir, "a.json", r#"{"source": "acme", "actions": []}"#);
        }
        let roots: Vec<TieredRoot> = dirs
            .iter()
            .map(|(dir, tier)| (dir.path().to_path_buf(), *tier))
            .collect();
        check_tiered(&roots, &[])
    }

    #[test]
    fn a_source_shadowed_by_an_earlier_tier_is_a_warning() {
        let dev = crate::testing::test_dir("check-shortcuts-shadow-dev");
        let system = crate::testing::test_dir("check-shortcuts-shadow-system");
        let report = tiered([(&dev, Tier::Dev), (&system, Tier::System)]);
        assert!(!report.has_errors(), "{report}");
        assert_eq!(report.warnings().count(), 1, "{report}");
        assert_eq!(
            report.warnings().next().unwrap().kind,
            IssueKind::ShadowedSource
        );
        assert_eq!(report.sources, 1);
    }

    #[test]
    fn a_source_declared_twice_in_one_tier_is_still_an_error() {
        let one = crate::testing::test_dir("check-shortcuts-same-tier-one");
        let two = crate::testing::test_dir("check-shortcuts-same-tier-two");
        let report = tiered([(&one, Tier::Dev), (&two, Tier::Dev)]);
        assert_eq!(report.errors().count(), 1, "{report}");
        assert_eq!(
            report.errors().next().unwrap().kind,
            IssueKind::DuplicateSource
        );
    }

    /// A `locales/` folder next to a catalog is skipped, exactly like
    /// `manifest::loader::walk` skips it — the planted file is invalid
    /// JSON, so if `walk` didn't skip the folder this would report an
    /// `invalid-json` error and count a second file.
    #[test]
    fn a_locales_folder_is_skipped_like_the_app_loader() {
        let dir = crate::testing::test_dir("check-shortcuts-skip-locales");
        write(
            &dir,
            "a.json",
            r#"{"source": "a", "actions": [
                {"id": "x", "label": "X", "global": "g", "defaults": ["SUPER + X"],
                 "description": "App: X"}
            ]}"#,
        );
        let locales = dir.path().join("locales");
        std::fs::create_dir_all(&locales).unwrap();
        std::fs::write(locales.join("en.json"), "{not json").unwrap();
        let report = check(&[dir.path().to_path_buf()], &[]);
        assert!(!report.has_errors(), "{report}");
        assert_eq!(report.files, 1);
    }

    /// A folder linking back to the root is a loop the walk enters once:
    /// the catalog is checked once, not once per lap until the path is too
    /// long.
    #[test]
    fn a_symlink_loop_under_a_root_is_walked_once() {
        let dir = crate::testing::test_dir("check-shortcuts-symlink-loop");
        let package = dir.path().join("acme");
        std::fs::create_dir_all(&package).unwrap();
        write(
            &dir,
            "acme/a.json",
            r#"{"source": "a", "actions": [
                {"id": "x", "label": "X", "global": "g", "defaults": ["SUPER + X"],
                 "description": "App: X"}
            ]}"#,
        );
        std::os::unix::fs::symlink("..", package.join("loop")).unwrap();
        let report = check(&[dir.path().to_path_buf()], &[]);
        assert!(!report.has_errors(), "{report}");
        assert_eq!(report.files, 1);
    }

    // -- `invalid-category` --

    fn manifest_with_keybinds_list(list: serde_json::Value) -> Value {
        serde_json::json!({
            "id": "shortcuts", "name": "Shortcuts", "icon": "gear", "category": "System",
            "order": 1, "configPath": "shortcuts",
            "sections": [{ "title": "S", "controls": [list] }]
        })
    }

    fn keybinds_list(groups: serde_json::Value) -> serde_json::Value {
        serde_json::json!({
            "type": "list", "source": "keybinds", "key": "shortcuts", "label": "Shortcuts",
            "groups": groups
        })
    }

    fn catalog_with(source: &str, id: &str, description: &str) -> Catalog {
        Catalog {
            source: source.to_string(),
            actions: vec![catalog::CatalogAction {
                id: id.to_string(),
                label: "$L".to_string(),
                dispatch: catalog::Dispatch::Global("g".to_string()),
                defaults: vec!["SUPER + Q".to_string()],
                description: Some(description.to_string()),
                is_modifier_tap: false,
                prebound: false,
                flags: Vec::new(),
            }],
            families: Vec::new(),
        }
    }

    #[test]
    fn declared_categories_reads_every_keybinds_list_s_group_where_category() {
        let manifest = manifest_with_keybinds_list(keybinds_list(serde_json::json!([
            { "id": "window", "title": "Windows", "where": { "category": "window" } },
            { "id": "app", "title": "Apps", "where": { "category": "app" } },
            { "id": "other", "title": "Other", "where": {} }
        ])));
        let categories = declared_categories(&[manifest]);
        assert_eq!(
            categories,
            HashSet::from(["window".to_string(), "app".to_string()]),
            "a catch-all {{}} group names no category of its own"
        );
    }

    #[test]
    fn declared_categories_ignores_a_list_bound_to_another_source() {
        let mut list = keybinds_list(serde_json::json!([
            { "id": "window", "title": "Windows", "where": { "category": "window" } }
        ]));
        list["source"] = serde_json::json!("network");
        let manifest = manifest_with_keybinds_list(list);
        assert!(declared_categories(&[manifest]).is_empty());
    }

    #[test]
    fn invalid_category_is_skipped_when_no_manifest_declares_any_category_yet() {
        let catalog = catalog_with("a", "x", "Window: Close");
        let loaded = vec![(Path::new("a.json"), &catalog)];
        let mut report = Report::default();
        check_categories(&loaded, &HashSet::new(), &mut report);
        assert!(!report.has_errors(), "{report:?}");
    }

    #[test]
    fn a_pre_bound_action_s_category_not_declared_anywhere_is_an_error() {
        let catalog = catalog_with("a", "x", "Windw: Close");
        let loaded = vec![(Path::new("a.json"), &catalog)];
        let known = HashSet::from(["window".to_string()]);
        let mut report = Report::default();
        check_categories(&loaded, &known, &mut report);
        assert_eq!(
            report.issues.iter().map(|i| i.kind).collect::<Vec<_>>(),
            vec![IssueKind::InvalidCategory]
        );
        assert!(
            report.issues[0].message.contains("\"windw\""),
            "{}",
            report.issues[0].message
        );
    }

    #[test]
    fn a_pre_bound_action_s_declared_category_is_valid() {
        let catalog = catalog_with("a", "x", "Window: Close");
        let loaded = vec![(Path::new("a.json"), &catalog)];
        let known = HashSet::from(["window".to_string()]);
        let mut report = Report::default();
        check_categories(&loaded, &known, &mut report);
        assert!(!report.has_errors(), "{report:?}");
    }

    #[test]
    fn an_action_with_no_category_prefix_at_all_is_never_flagged() {
        let catalog = catalog_with("a", "x", "Close");
        let loaded = vec![(Path::new("a.json"), &catalog)];
        let known = HashSet::from(["window".to_string()]);
        let mut report = Report::default();
        check_categories(&loaded, &known, &mut report);
        assert!(!report.has_errors(), "{report:?}");
    }

    // -- Families --

    fn family_json(id: &str, description: &str, members: &str) -> String {
        format!(
            r#"{{"source": "s", "families": [
                {{"id": {id:?}, "label": "$L", "description": {description:?},
                  "members": [{members}]}}
            ]}}"#
        )
    }

    /// Review fix: `check()` never had a positive family test — every
    /// existing one asserts an error. A valid family gives 0 issues, and
    /// the summary counts it (`report.families`), which used to stay 0
    /// even with families loaded (a dropped or missing family was
    /// invisible in the summary).
    #[test]
    fn a_valid_family_produces_no_errors_and_is_counted() {
        let dir = crate::testing::test_dir("check-shortcuts-family-valid");
        write(
            &dir,
            "a.json",
            &family_json(
                "workspaceFocus",
                "Workspace: Go to workspace {n}",
                r#"{"n": 1, "combo": "SUPER + code:10"}, {"n": 2, "combo": "SUPER + code:11"}"#,
            ),
        );
        let report = check(&[dir.path().to_path_buf()], &[]);
        assert!(!report.has_errors(), "{report}");
        assert_eq!(report.families, 1);
    }

    /// The shape every digit family has now — physical keys.
    #[test]
    fn a_code_combo_parses_in_a_family() {
        let dir = crate::testing::test_dir("check-shortcuts-family-codes");
        write(
            &dir,
            "a.json",
            &family_json(
                "workspaceFocus",
                "Workspace: Go to workspace {n}",
                r#"{"n": 1, "combo": "SUPER + code:10"}, {"n": 2, "combo": "SUPER + code:11"}"#,
            ),
        );
        let report = check(&[dir.path().to_path_buf()], &[]);
        assert!(report.issues.is_empty(), "{report}");
        assert_eq!(report.families, 1);
    }

    /// Two members of one family sharing a combo — an intra-family
    /// duplicate — is caught the same way as any other repeated combo
    /// (`duplicate-combo`), not only a cross-family or cross-action one.
    #[test]
    fn two_members_of_the_same_family_sharing_a_combo_is_an_error() {
        let dir = crate::testing::test_dir("check-shortcuts-family-self-dup-combo");
        write(
            &dir,
            "a.json",
            r#"{"source": "s", "families": [
                {"id": "workspaceFocus", "label": "$L",
                 "description": "Workspace: Go to workspace {n}",
                 "members": [{"n": 1, "combo": "SUPER + 1"}, {"n": 2, "combo": "SUPER + 1"}]}
            ]}"#,
        );
        // Two members with the same `n` is rejected at load time
        // (`FamilyDuplicateMember`) before this combo repeat is ever
        // reached — distinct `n`s sharing a combo is the case this proves.
        let report = check(&[dir.path().to_path_buf()], &[]);
        assert!(report
            .issues
            .iter()
            .any(|i| i.kind == IssueKind::DuplicateCombo));
    }

    /// `"prebound": true` with no defaults is a clean pre-bound action.
    #[test]
    fn a_prebound_action_with_no_defaults_is_accepted() {
        let dir = crate::testing::test_dir("check-shortcuts-prebound-ok");
        write(
            &dir,
            "a.json",
            r#"{"source": "a", "actions": [
                {"id": "notes", "label": "Notes", "global": "g", "prebound": true,
                 "defaults": [], "description": "Workspace: Show or hide Notes"}
            ]}"#,
        );
        let report = check(&[dir.path().to_path_buf()], &[]);
        assert!(report.issues.is_empty(), "{report}");
        assert_eq!(report.actions, 1);
    }

    #[test]
    fn prebound_without_a_description_is_an_error_naming_the_action() {
        let dir = crate::testing::test_dir("check-shortcuts-prebound-no-description");
        write(
            &dir,
            "a.json",
            r#"{"source": "a", "actions": [
                {"id": "notes", "label": "Notes", "global": "g", "prebound": true}
            ]}"#,
        );
        let report = check(&[dir.path().to_path_buf()], &[]);
        assert_eq!(
            report.issues.iter().map(|i| i.kind).collect::<Vec<_>>(),
            vec![IssueKind::PreboundWithoutDescription]
        );
        assert!(report.issues[0].message.contains("\"notes\""), "{report}");
        assert!(report.has_errors());
    }

    #[test]
    fn prebound_with_a_kind_is_an_error_naming_the_action() {
        let dir = crate::testing::test_dir("check-shortcuts-prebound-kind");
        write(
            &dir,
            "a.json",
            r#"{"source": "a", "actions": [
                {"id": "tap", "label": "Tap", "global": "g", "prebound": true,
                 "kind": "modifierTap", "description": "Shell: Tap"}
            ]}"#,
        );
        let report = check(&[dir.path().to_path_buf()], &[]);
        assert_eq!(
            report.issues.iter().map(|i| i.kind).collect::<Vec<_>>(),
            vec![IssueKind::PreboundWithKind]
        );
        assert!(report.issues[0].message.contains("\"tap\""), "{report}");
        assert!(report.has_errors());
    }

    #[test]
    fn a_family_bad_template_is_an_error() {
        let dir = crate::testing::test_dir("check-shortcuts-family-template");
        write(
            &dir,
            "a.json",
            &family_json(
                "workspaceFocus",
                "Workspace: no placeholder",
                r#"{"n": 1, "combo": "SUPER + 1"}, {"n": 2, "combo": "SUPER + 2"}"#,
            ),
        );
        let report = check(&[dir.path().to_path_buf()], &[]);
        assert_eq!(
            report.issues.iter().map(|i| i.kind).collect::<Vec<_>>(),
            vec![IssueKind::FamilyBadTemplate]
        );
    }

    #[test]
    fn a_family_mixed_modifiers_is_an_error() {
        let dir = crate::testing::test_dir("check-shortcuts-family-mixed");
        write(
            &dir,
            "a.json",
            &family_json(
                "workspaceFocus",
                "Workspace: Go to workspace {n}",
                r#"{"n": 1, "combo": "SUPER + 1"}, {"n": 2, "combo": "SUPER + ALT + 2"}"#,
            ),
        );
        let report = check(&[dir.path().to_path_buf()], &[]);
        assert_eq!(
            report.issues.iter().map(|i| i.kind).collect::<Vec<_>>(),
            vec![IssueKind::FamilyMixedModifiers]
        );
    }

    #[test]
    fn a_family_duplicate_member_is_an_error() {
        let dir = crate::testing::test_dir("check-shortcuts-family-dup-member");
        write(
            &dir,
            "a.json",
            &family_json(
                "workspaceFocus",
                "Workspace: Go to workspace {n}",
                r#"{"n": 1, "combo": "SUPER + 1"}, {"n": 1, "combo": "SUPER + ALT + 1"}"#,
            ),
        );
        let report = check(&[dir.path().to_path_buf()], &[]);
        assert_eq!(
            report.issues.iter().map(|i| i.kind).collect::<Vec<_>>(),
            vec![IssueKind::FamilyDuplicateMember]
        );
    }

    #[test]
    fn a_family_with_too_few_members_is_an_error() {
        let dir = crate::testing::test_dir("check-shortcuts-family-too-few");
        write(
            &dir,
            "a.json",
            &family_json(
                "workspaceFocus",
                "Workspace: Go to workspace {n}",
                r#"{"n": 1, "combo": "SUPER + 1"}"#,
            ),
        );
        let report = check(&[dir.path().to_path_buf()], &[]);
        assert_eq!(
            report.issues.iter().map(|i| i.kind).collect::<Vec<_>>(),
            vec![IssueKind::FamilyTooFewMembers]
        );
    }

    #[test]
    fn a_family_declaring_editable_true_is_an_error() {
        let dir = crate::testing::test_dir("check-shortcuts-family-editable");
        write(
            &dir,
            "a.json",
            r#"{"source": "s", "families": [
                {"id": "workspaceFocus", "label": "$L", "editable": true,
                 "description": "Workspace: Go to workspace {n}",
                 "members": [{"n": 1, "combo": "SUPER + 1"}, {"n": 2, "combo": "SUPER + 2"}]}
            ]}"#,
        );
        let report = check(&[dir.path().to_path_buf()], &[]);
        assert_eq!(
            report.issues.iter().map(|i| i.kind).collect::<Vec<_>>(),
            vec![IssueKind::FamilyNotEditable]
        );
    }

    #[test]
    fn two_families_sharing_an_id_within_one_source_is_an_error() {
        let dir = crate::testing::test_dir("check-shortcuts-family-dup-id");
        write(
            &dir,
            "a.json",
            r#"{"source": "s", "families": [
                {"id": "dup", "label": "$L", "description": "Workspace: Go to workspace {n}",
                 "members": [{"n": 1, "combo": "SUPER + code:10"}, {"n": 2, "combo": "SUPER + code:11"}]},
                {"id": "dup", "label": "$L", "description": "Workspace: Send to workspace {n}",
                 "members": [{"n": 1, "combo": "SUPER + ALT + code:10"}, {"n": 2, "combo": "SUPER + ALT + code:11"}]}
            ]}"#,
        );
        let report = check(&[dir.path().to_path_buf()], &[]);
        assert_eq!(
            report.issues.iter().map(|i| i.kind).collect::<Vec<_>>(),
            vec![IssueKind::DuplicateFamilyId]
        );
    }

    #[test]
    fn a_family_id_equal_to_an_action_id_of_the_same_source_is_an_error() {
        let dir = crate::testing::test_dir("check-shortcuts-family-vs-action-id");
        write(
            &dir,
            "a.json",
            r#"{"source": "s",
                "actions": [{"id": "workspaceFocus", "label": "X", "global": "g"}],
                "families": [
                    {"id": "workspaceFocus", "label": "$L",
                     "description": "Workspace: Go to workspace {n}",
                     "members": [{"n": 1, "combo": "SUPER + 1"}, {"n": 2, "combo": "SUPER + 2"}]}
                ]}"#,
        );
        let report = check(&[dir.path().to_path_buf()], &[]);
        assert_eq!(
            report.issues.iter().map(|i| i.kind).collect::<Vec<_>>(),
            vec![IssueKind::DuplicateFamilyId]
        );
    }

    #[test]
    fn a_family_member_combo_duplicating_an_action_default_is_an_error() {
        let dir = crate::testing::test_dir("check-shortcuts-family-vs-action-combo");
        write(
            &dir,
            "a.json",
            r#"{"source": "a", "actions": [
                {"id": "x", "label": "X", "global": "g", "defaults": ["SUPER + code:10"],
                 "description": "App: X"}
            ]}"#,
        );
        write(
            &dir,
            "b.json",
            &family_json(
                "workspaceFocus",
                "Workspace: Go to workspace {n}",
                r#"{"n": 1, "combo": "super+code:10"}, {"n": 2, "combo": "SUPER + code:11"}"#,
            ),
        );
        let report = check(&[dir.path().to_path_buf()], &[]);
        assert_eq!(
            report.issues.iter().map(|i| i.kind).collect::<Vec<_>>(),
            vec![IssueKind::DuplicateCombo]
        );
    }

    #[test]
    fn two_families_sharing_a_member_combo_across_sources_is_an_error() {
        let dir = crate::testing::test_dir("check-shortcuts-family-vs-family-combo");
        write(
            &dir,
            "a.json",
            &family_json(
                "workspaceFocus",
                "Workspace: Go to workspace {n}",
                r#"{"n": 1, "combo": "SUPER + code:10"}, {"n": 2, "combo": "SUPER + code:11"}"#,
            ),
        );
        let mut text = family_json(
            "workspaceSend",
            "Workspace: Move the window to workspace {n}",
            r#"{"n": 1, "combo": "SUPER + code:10"}, {"n": 2, "combo": "SUPER + code:12"}"#,
        );
        text = text.replacen("\"source\": \"s\"", "\"source\": \"t\"", 1);
        write(&dir, "b.json", &text);
        let report = check(&[dir.path().to_path_buf()], &[]);
        assert_eq!(
            report.issues.iter().map(|i| i.kind).collect::<Vec<_>>(),
            vec![IssueKind::DuplicateCombo]
        );
    }

    fn family_catalog_with(source: &str, id: &str, description: &str) -> Catalog {
        Catalog {
            source: source.to_string(),
            actions: Vec::new(),
            families: vec![catalog::Family {
                id: id.to_string(),
                description: description.to_string(),
                label: "$L".to_string(),
                members: vec![
                    catalog::FamilyMember {
                        n: 1,
                        combo: "SUPER + 1".to_string(),
                    },
                    catalog::FamilyMember {
                        n: 2,
                        combo: "SUPER + 2".to_string(),
                    },
                ],
            }],
        }
    }

    #[test]
    fn a_family_s_category_not_declared_anywhere_is_an_error() {
        let catalog = family_catalog_with("a", "x", "Windw: Go to workspace {n}");
        let loaded = vec![(Path::new("a.json"), &catalog)];
        let known = HashSet::from(["window".to_string()]);
        let mut report = Report::default();
        check_categories(&loaded, &known, &mut report);
        assert_eq!(
            report.issues.iter().map(|i| i.kind).collect::<Vec<_>>(),
            vec![IssueKind::InvalidCategory]
        );
    }

    #[test]
    fn a_family_s_declared_category_is_valid() {
        let catalog = family_catalog_with("a", "x", "Window: Go to workspace {n}");
        let loaded = vec![(Path::new("a.json"), &catalog)];
        let known = HashSet::from(["window".to_string()]);
        let mut report = Report::default();
        check_categories(&loaded, &known, &mut report);
        assert!(!report.has_errors(), "{report:?}");
    }
}
