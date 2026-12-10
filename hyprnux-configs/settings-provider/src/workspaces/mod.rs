//! The workspace pins engine: what Settings' `workspacePins`
//! source read, taken over by the utility. A pin is stored in the
//! `hyprland` store (`workspacePins.<id>`: a screen, `""` for none) and
//! written to `settings.lua` with the default apps.
//!
//! - [`rules`]: the pure rules (the check a pin goes through before it is
//!   written, the spread, the effective rules), the twin of Settings'.
//! - [`outputs`]: the connected screens and the name a pin gives each.
//! - [`command`]: `workspaces state`, what the Workspaces page shows next
//!   to the pins: why a stored pin is refused, where the person's own
//!   Hyprland config pins a workspace instead (`hyprctl workspacerules
//!   -j`), and the automatic spread over the connected screens (`hyprctl
//!   monitors all -j`). Both reads go through the [`crate::compositor`]
//!   seam, so behind `compositor::decide`, and only in a Hyprland session.

pub mod command;
pub mod outputs;
pub mod rules;

/// The `hyprland` store's object of pins.
pub const STORE_KEY: &str = "workspacePins";

/// What the bar shows when Settings gives no count (the `shell` store's
/// own default for `bar.workspaceCount`).
pub const DEFAULT_COUNT: u8 = 10;
