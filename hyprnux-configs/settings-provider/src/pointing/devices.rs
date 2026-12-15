//! The pointing devices plugged in, and what each one is: read from the
//! kernel's input list (`/proc/bus/input/devices`), each node's device
//! number (`/sys/class/input/eventN/dev`) and udev's database
//! (`/run/udev/data/c13:N`), all readable without rights. Hyprland's own
//! device list gives no type (a touchpad is listed among the mice), udev
//! does.
//!
//! The pages use it to show what applies (a Touchpad page only with a
//! touchpad, the clickpad's two-finger tap, a touchscreen's option) and to
//! measure a touchpad. The base's own consumer classifies the devices
//! again for Hyprland (`hyprnux-configs`' `lib/pointing`), by the same
//! rules: the bus is udev's `ID_BUS` alone (a virtual pointer has none),
//! libinput's « external mouse », a name counted twice for a node that is
//! a keyboard too, the dpi the base's curves take. A device's Hyprland
//! name is kept only without a control character ([`hypr_name`]): only
//! then is it ever named to Hyprland (a measurement).
//!
//! [`scan`] is pure file reads over [`Roots`] (fixtures in tests). The
//! udev event that has it read again (a node of the `input` subsystem
//! added or removed) is read by Settings' `hyprland_input::monitor`, which
//! then asks `input state` again.

use std::path::PathBuf;

/// Where the device facts are read.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Roots {
    /// The kernel's input device list.
    pub proc_devices: PathBuf,
    /// `/sys/class/input`, each `eventN/dev`.
    pub sys_class_input: PathBuf,
    /// udev's database, one `c<major>:<minor>` file per node.
    pub udev_data: PathBuf,
}

impl Roots {
    /// The real ones.
    pub fn system() -> Self {
        Self {
            proc_devices: PathBuf::from("/proc/bus/input/devices"),
            sys_class_input: PathBuf::from("/sys/class/input"),
            udev_data: PathBuf::from("/run/udev/data"),
        }
    }

    /// Fixture roots under `dir`: `proc-devices`, `sys/class/input` and
    /// `udev` (a test's, or the fake computer a debug build's fixture
    /// session names: `crate::input_session::Machine::under`).
    #[cfg(any(test, debug_assertions))]
    pub fn under(dir: &std::path::Path) -> Self {
        Self {
            proc_devices: dir.join("proc-devices"),
            sys_class_input: dir.join("sys/class/input"),
            udev_data: dir.join("udev"),
        }
    }
}

/// What a device is, as udev says (the first that holds, in this order).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Kind {
    Touchpad,
    PointingStick,
    Touchscreen,
    Tablet,
    Mouse,
    /// A keyboard or anything else that doesn't point.
    Other,
}

/// Where a device is fitted.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Integration {
    Internal,
    External,
}

/// What a node's capability lists in the kernel's input list declare: the
/// extra mouse buttons and the horizontal scroll of a wheel.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct Declared {
    /// `BTN_SIDE` (275) to `BTN_TASK` (279), in that order: the buttons
    /// Settings offers a shortcut on (`B: KEY=`).
    pub buttons: [bool; EXTRA_BUTTONS],
    /// `REL_HWHEEL`: a wheel that tilts or scrolls sideways (`B: REL=`).
    pub horizontal_wheel: bool,
}

impl Declared {
    /// What either of the two declares.
    fn union(self, other: Self) -> Self {
        let mut buttons = self.buttons;
        for (button, other) in buttons.iter_mut().zip(other.buttons) {
            *button |= other;
        }
        Self {
            buttons,
            horizontal_wheel: self.horizontal_wheel || other.horizontal_wheel,
        }
    }
}

/// One input node.
#[derive(Debug, Clone, PartialEq)]
pub struct Device {
    /// The kernel's name (`Apple Inc. Magic Trackpad`).
    pub name: String,
    /// The name Hyprland gives it (`apple-inc.-magic-trackpad`), without
    /// the `-1` it adds to a second device of the same name; `None` when
    /// that name would hold a control character: never named to Hyprland.
    pub hypr_name: Option<String>,
    /// Its node (`event26`).
    pub event: String,
    pub kind: Kind,
    /// udev calls it a mouse (`ID_INPUT_MOUSE`), whatever else it is.
    pub mouse: bool,
    pub integration: Option<Integration>,
    /// udev's `ID_BUS`: `usb`, `bluetooth`, `i2c`…; `None` for a virtual
    /// device, which has none.
    pub bus: Option<String>,
    /// A touchpad whose whole surface is the button (`INPUT_PROP_BUTTONPAD`).
    pub clickpad: bool,
    /// Its width as udev says (`ID_INPUT_WIDTH_MM`).
    pub width_mm: Option<f64>,
    /// The mouse's dpi as udev's hardware database says (`MOUSE_DPI`) and
    /// libinput reads it: the one marked `*` when it lists several, else
    /// the last.
    pub dpi: Option<u32>,
    /// The same as the base's curves read it: the first number.
    pub base_dpi: Option<u32>,
    /// It has keys too (`ID_INPUT_KEY`).
    pub keys: bool,
    /// The extra buttons and the horizontal wheel the kernel says it has.
    pub declared: Declared,
    /// How many Hyprland devices carry its name, itself included: one per
    /// node of the kernel's list, two for a node that is a keyboard and a
    /// pointer.
    pub same_name: usize,
}

impl Device {
    /// libinput's own rule for an external mouse: a mouse or a pointing
    /// stick on USB or Bluetooth, or a pointing stick said to be external.
    /// A wireless receiver counts while plugged in, its mouse off or not.
    pub fn is_external_mouse(&self) -> bool {
        let wired = matches!(self.bus.as_deref(), Some("usb" | "bluetooth"));
        let stick = self.kind == Kind::PointingStick;
        ((self.mouse || stick) && wired)
            || (stick && self.integration == Some(Integration::External))
    }

    /// A touchpad udev says is fitted in the computer: the one the « turn
    /// off with a mouse » setting turns off. Settings' page asks it; here
    /// only the tests do (`input state` hands the integration over).
    #[cfg(test)]
    pub fn is_internal_touchpad(&self) -> bool {
        self.kind == Kind::Touchpad && self.integration == Some(Integration::Internal)
    }

    /// A touchpad udev says is plugged in (tests only, as above).
    #[cfg(test)]
    pub fn is_external_touchpad(&self) -> bool {
        self.kind == Kind::Touchpad && self.integration == Some(Integration::External)
    }

    /// Its Hyprland name when a block under it reaches this device alone,
    /// as the base decides: alone under its name, not a keyboard too.
    pub fn unique_name(&self) -> Option<&str> {
        (self.same_name == 1 && !self.keys)
            .then_some(self.hypr_name.as_deref())
            .flatten()
    }

    /// A touchpad that can be measured: its width known, a name of its own
    /// that the session may be handed.
    pub fn measurable(&self) -> bool {
        self.kind == Kind::Touchpad
            && self
                .unique_name()
                .is_some_and(super::settings::is_device_name)
            && self.width_mm.is_some_and(|width| width > 0.0)
    }
}

/// The devices plugged in, in the kernel's order.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Devices {
    pub list: Vec<Device>,
    /// Whether the list was read (a fixture or the system): before, the
    /// pages assume nothing is missing.
    pub known: bool,
}

impl Devices {
    pub fn touchpads(&self) -> impl Iterator<Item = &Device> {
        self.list
            .iter()
            .filter(|device| device.kind == Kind::Touchpad)
    }

    fn any(&self, kind: Kind) -> bool {
        self.list.iter().any(|device| device.kind == kind)
    }

    pub fn has_touchpad(&self) -> bool {
        self.any(Kind::Touchpad)
    }

    pub fn has_touchscreen(&self) -> bool {
        self.any(Kind::Touchscreen)
    }

    pub fn has_tablet(&self) -> bool {
        self.any(Kind::Tablet)
    }

    pub fn has_clickpad(&self) -> bool {
        self.touchpads().any(|device| device.clickpad)
    }

    #[cfg(test)]
    pub fn has_external_mouse(&self) -> bool {
        self.list.iter().any(Device::is_external_mouse)
    }

    /// Whether something points once every touchpad is off (the
    /// Touchpad switch turns them all off, plugged-in ones too): an
    /// external mouse (libinput's rule) or a pointing stick. A fitted
    /// touchpad's own mouse node, a PS/2 fallback and virtual pointers
    /// (no bus) don't count.
    pub fn has_other_pointer(&self) -> bool {
        self.list
            .iter()
            .any(|device| device.is_external_mouse() || device.kind == Kind::PointingStick)
    }

    /// What the real mice plugged in declare, all of them together: the
    /// nodes udev calls a mouse (not a touchpad, a touchscreen, a tablet
    /// nor a pointing stick) that sit on a bus. A virtual pointer has no
    /// bus: it may declare every button without any being there.
    pub fn declared_by_mice(&self) -> Declared {
        self.list
            .iter()
            .filter(|device| device.kind == Kind::Mouse && device.bus.is_some())
            .fold(Declared::default(), |all, device| {
                all.union(device.declared)
            })
    }

    /// The touchpad whose Hyprland name is `hypr_name`.
    pub fn touchpad(&self, hypr_name: &str) -> Option<&Device> {
        self.touchpads()
            .find(|device| device.hypr_name.as_deref() == Some(hypr_name))
    }

    /// The mouse whose dpi the base's curves take: the first mouse (not a
    /// touchpad nor a pointing stick) udev gives a dpi for, an external
    /// one first.
    fn dpi_mouse(&self) -> Option<&Device> {
        let mice = || {
            self.list.iter().filter(|device| {
                device.mouse
                    && !matches!(device.kind, Kind::Touchpad | Kind::PointingStick)
                    && device.base_dpi.is_some()
            })
        };
        mice()
            .find(|device| device.is_external_mouse())
            .or_else(|| mice().next())
    }

    /// The dpi that mouse says it has, as libinput reads it: what the page
    /// shows, and what Standard normalizes with.
    pub fn mouse_dpi(&self) -> Option<u32> {
        self.dpi_mouse().and_then(|device| device.dpi)
    }

    /// The dpi the base's curves take without one from the page: that
    /// mouse's, as the base reads it, else 1000.
    pub fn base_dpi(&self) -> u32 {
        self.dpi_mouse()
            .and_then(|device| device.base_dpi)
            .unwrap_or(super::curve::DEFAULT_DPI as u32)
    }
}

/// The name Hyprland gives a device called `name`: lowercase ASCII, and a
/// space, a newline or a comma becomes `-`; `None` when it would hold any
/// other control character (a NUL, an escape, DEL…), which Hyprland keeps
/// as it is: such a name is never handed to it.
pub fn hypr_name(name: &str) -> Option<String> {
    let mapped: String = name
        .chars()
        .map(|c| match c {
            ' ' | '\n' | ',' => '-',
            c => c.to_ascii_lowercase(),
        })
        .collect();
    (!mapped.chars().any(char::is_control)).then_some(mapped)
}

/// How many extra buttons Settings offers: the kernel's codes 275 to 279
/// (`BTN_SIDE`, `BTN_EXTRA`, then three whose names mislead).
pub const EXTRA_BUTTONS: usize = 5;

/// The first of them, `BTN_SIDE`.
const FIRST_EXTRA_BUTTON: usize = 275;

/// `REL_HWHEEL`'s bit in the relative axes (`B: REL=`).
const REL_HWHEEL: usize = 6;

/// The bits of a word of the kernel's masks: they are printed as the
/// machine's `unsigned long`, which is 64 bits wide on the targets this
/// ships for.
const WORD_BITS: usize = u64::BITS as usize;

/// One block of the kernel's list: its name, its event node, its
/// properties bitmask and its key and relative-axis masks.
#[derive(Debug, Default)]
struct Entry {
    name: Option<String>,
    event: Option<String>,
    props: u64,
    keys: Vec<u64>,
    rel: Vec<u64>,
}

impl Entry {
    fn declared(&self) -> Declared {
        Declared {
            buttons: std::array::from_fn(|n| mask_bit(&self.keys, FIRST_EXTRA_BUTTON + n)),
            horizontal_wheel: mask_bit(&self.rel, REL_HWHEEL),
        }
    }
}

/// A mask as the kernel prints it (`B: KEY=1f0000 0 0 0 0`): hexadecimal
/// words separated by spaces, the highest first, and the last one the bits
/// 0 to 63. A mask with a word that isn't hexadecimal (or is wider than a
/// word) declares nothing.
fn mask(text: &str) -> Vec<u64> {
    text.split_whitespace()
        .map(|word| u64::from_str_radix(word, 16).ok())
        .collect::<Option<Vec<u64>>>()
        .unwrap_or_default()
}

/// Whether `bit` is set in `mask`: a bit above the mask's words is not.
fn mask_bit(mask: &[u64], bit: usize) -> bool {
    mask.len()
        .checked_sub(1 + bit / WORD_BITS)
        .and_then(|at| mask.get(at))
        .is_some_and(|word| (word >> (bit % WORD_BITS)) & 1 == 1)
}

fn entries(text: &str) -> Vec<Entry> {
    let mut out = Vec::new();
    let mut entry = Entry::default();
    for line in text.lines().chain(std::iter::once("")) {
        if line.trim().is_empty() {
            if entry.name.is_some() || entry.event.is_some() {
                out.push(std::mem::take(&mut entry));
            }
            continue;
        }
        if let Some(rest) = line.strip_prefix("N: Name=") {
            // Between the first quote and the last, as the base reads it:
            // a name's own quotes stay.
            entry.name = rest
                .strip_prefix('"')
                .and_then(|name| name.rsplit_once('"'))
                .map(|(name, _)| name.to_string());
        } else if let Some(rest) = line.strip_prefix("H: Handlers=") {
            entry.event = rest
                .split_whitespace()
                .find(|handler| {
                    handler
                        .strip_prefix("event")
                        .is_some_and(|n| !n.is_empty() && n.bytes().all(|b| b.is_ascii_digit()))
                })
                .map(str::to_string);
        } else if let Some(rest) = line.strip_prefix("B: PROP=") {
            entry.props = u64::from_str_radix(rest.trim(), 16).unwrap_or(0);
        } else if let Some(rest) = line.strip_prefix("B: KEY=") {
            entry.keys = mask(rest);
        } else if let Some(rest) = line.strip_prefix("B: REL=") {
            entry.rel = mask(rest);
        }
    }
    out
}

/// udev's properties of a node (`E:KEY=value` lines).
fn udev_properties(text: &str) -> Vec<(String, String)> {
    text.lines()
        .filter_map(|line| line.strip_prefix("E:"))
        .filter_map(|pair| pair.split_once('='))
        .map(|(key, value)| (key.to_string(), value.to_string()))
        .collect()
}

/// `MOUSE_DPI` as libinput reads it (`parse_mouse_dpi_property`): the
/// value marked `*` when it lists several (`400@125 *800@125 1600@125`),
/// else the last; within 100 to 32000.
fn mouse_dpi(value: &str) -> Option<u32> {
    let pick = value
        .split_whitespace()
        .find(|entry| entry.starts_with('*'))
        .or_else(|| value.split_whitespace().last())?;
    let dpi = pick.trim_start_matches('*').split('@').next()?;
    dpi.parse().ok().filter(|dpi| (100..=32000).contains(dpi))
}

/// `MOUSE_DPI` as the base's curves read it: its first number, a `*`
/// before it allowed.
fn base_dpi(value: &str) -> Option<u32> {
    let digits: String = value
        .strip_prefix('*')
        .unwrap_or(value)
        .chars()
        .take_while(char::is_ascii_digit)
        .collect();
    digits.parse().ok()
}

/// `INPUT_PROP_BUTTONPAD`'s bit.
const BUTTONPAD: u64 = 1 << 2;

/// Every input node with an event node, classified (see the module doc).
/// A node whose udev data can't be read is left out: udev hasn't set it up
/// yet, and its event will come.
pub fn scan(roots: &Roots) -> Devices {
    let Ok(text) = std::fs::read_to_string(&roots.proc_devices) else {
        return Devices::default();
    };
    let entries = entries(&text);
    let mut list = Vec::new();
    for entry in &entries {
        let (Some(name), Some(event)) = (&entry.name, &entry.event) else {
            continue;
        };
        let Ok(number) = std::fs::read_to_string(roots.sys_class_input.join(event).join("dev"))
        else {
            continue;
        };
        let number = number.trim();
        if number.is_empty() || !number.bytes().all(|b| b.is_ascii_digit() || b == b':') {
            continue;
        }
        let Ok(data) = std::fs::read_to_string(roots.udev_data.join(format!("c{number}"))) else {
            continue;
        };
        let properties = udev_properties(&data);
        let get = |key: &str| {
            properties
                .iter()
                .find(|(name, _)| name == key)
                .map(|(_, value)| value.as_str())
        };
        let flag = |key: &str| get(key) == Some("1");
        let kind = if flag("ID_INPUT_TOUCHPAD") {
            Kind::Touchpad
        } else if flag("ID_INPUT_POINTINGSTICK") {
            Kind::PointingStick
        } else if flag("ID_INPUT_TOUCHSCREEN") {
            Kind::Touchscreen
        } else if flag("ID_INPUT_TABLET") {
            Kind::Tablet
        } else if flag("ID_INPUT_MOUSE") {
            Kind::Mouse
        } else {
            Kind::Other
        };
        let integration = get("ID_INTEGRATION")
            .or_else(|| get("ID_INPUT_TOUCHPAD_INTEGRATION"))
            .and_then(|value| match value {
                "internal" => Some(Integration::Internal),
                "external" => Some(Integration::External),
                _ => None,
            });
        let keys = flag("ID_INPUT_KEY");
        let points = matches!(kind, Kind::Touchpad | Kind::PointingStick) || flag("ID_INPUT_MOUSE");
        list.push(Device {
            name: name.clone(),
            hypr_name: hypr_name(name),
            event: event.clone(),
            kind,
            mouse: flag("ID_INPUT_MOUSE"),
            integration,
            bus: get("ID_BUS")
                .filter(|bus| !bus.is_empty())
                .map(str::to_string),
            clickpad: entry.props & BUTTONPAD != 0,
            width_mm: get("ID_INPUT_WIDTH_MM")
                .and_then(|width| width.parse::<f64>().ok())
                .filter(|width| width.is_finite() && *width > 0.0),
            dpi: get("MOUSE_DPI").and_then(mouse_dpi),
            base_dpi: get("MOUSE_DPI").and_then(base_dpi),
            keys,
            declared: entry.declared(),
            // Counted below, once every node is read.
            same_name: if keys && points { 2 } else { 1 },
        });
    }
    // A name's count: every node under it, a keyboard and pointer twice.
    let counts: Vec<usize> = list
        .iter()
        .map(|device| {
            list.iter()
                .filter(|other| other.hypr_name == device.hypr_name)
                .map(|other| other.same_name)
                .sum()
        })
        .collect();
    for (device, count) in list.iter_mut().zip(counts) {
        device.same_name = count;
    }
    Devices { list, known: true }
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use std::path::Path;

    /// The machine the study read: six pointers and a keyboard, among
    /// them an I2C touchpad and its "Mouse" node, a Magic Trackpad on
    /// Bluetooth, a PS/2 mouse, two virtual pointers, a touchscreen.
    pub(crate) fn fixture(dir: &Path) -> Roots {
        let roots = Roots::under(dir);
        let nodes: [(&str, &str, u16, &str, &str, &str); 8] = [
            (
                "VEN_06CB:00 06CB:CFF9 Touchpad",
                "event13",
                0x18,
                "5",
                "13:77",
                "E:ID_INPUT=1\nE:ID_INPUT_TOUCHPAD=1\nE:ID_INPUT_WIDTH_MM=115\nE:ID_INPUT_TOUCHPAD_INTEGRATION=internal\nE:LIBINPUT_DEVICE_GROUP=18/6cb/cff9\n",
            ),
            (
                "VEN_06CB:00 06CB:CFF9 Mouse",
                "event12",
                0x18,
                "0",
                "13:76",
                "E:ID_INPUT=1\nE:ID_INPUT_MOUSE=1\nE:LIBINPUT_DEVICE_GROUP=18/6cb/cff9\n",
            ),
            (
                "Apple Inc. Magic Trackpad",
                "event26",
                0x05,
                "5",
                "13:90",
                "E:ID_INPUT=1\nE:ID_INPUT_TOUCHPAD=1\nE:ID_BUS=bluetooth\nE:ID_INPUT_WIDTH_MM=160\nE:ID_INTEGRATION=external\n",
            ),
            (
                "PS/2 Generic Mouse",
                "event5",
                0x11,
                "0",
                "13:69",
                "E:ID_INPUT=1\nE:ID_INPUT_MOUSE=1\n",
            ),
            // The kernel says USB for keyd's virtual pointer; udev says no
            // bus, and that is what counts.
            (
                "keyd virtual pointer",
                "event7",
                0x03,
                "0",
                "13:71",
                "E:ID_INPUT=1\nE:ID_INPUT_MOUSE=1\nE:ID_BUS=\n",
            ),
            (
                "ydotoold virtual device",
                "event8",
                0x06,
                "0",
                "13:72",
                "E:ID_INPUT=1\nE:ID_INPUT_MOUSE=1\nE:ID_INPUT_KEY=1\n",
            ),
            (
                "ydotoold virtual device",
                "event9",
                0x06,
                "0",
                "13:73",
                "E:ID_INPUT=1\nE:ID_INPUT_KEY=1\nE:ID_INPUT_KEYBOARD=1\n",
            ),
            (
                "FTSC1000:00 2808:3DC2",
                "event15",
                0x18,
                "2",
                "13:79",
                "E:ID_INPUT=1\nE:ID_INPUT_TOUCHSCREEN=1\n",
            ),
        ];
        let mut proc = String::new();
        for (name, event, bus, props, number, udev) in nodes {
            proc.push_str(&format!(
                "I: Bus={bus:04x} Vendor=06cb Product=cff9 Version=0100\nN: Name=\"{name}\"\nP: Phys=\nS: Sysfs=/devices/x\nU: Uniq=\nH: Handlers=mouse0 {event} \nB: PROP={props}\nB: EV=b\n\n"
            ));
            let sys = roots.sys_class_input.join(event);
            std::fs::create_dir_all(&sys).unwrap();
            std::fs::write(sys.join("dev"), format!("{number}\n")).unwrap();
            std::fs::create_dir_all(&roots.udev_data).unwrap();
            std::fs::write(roots.udev_data.join(format!("c{number}")), udev).unwrap();
        }
        std::fs::write(&roots.proc_devices, proc).unwrap();
        roots
    }

    /// A USB mouse plugged into the fixture, with its dpi.
    pub(crate) fn plug_usb_mouse(roots: &Roots) {
        let mut proc = std::fs::read_to_string(&roots.proc_devices).unwrap();
        proc.push_str("I: Bus=0003 Vendor=046d Product=c08b Version=0111\nN: Name=\"Logitech G502\"\nH: Handlers=mouse3 event30 \nB: PROP=0\n\n");
        std::fs::write(&roots.proc_devices, proc).unwrap();
        let sys = roots.sys_class_input.join("event30");
        std::fs::create_dir_all(&sys).unwrap();
        std::fs::write(sys.join("dev"), "13:94\n").unwrap();
        std::fs::write(
            roots.udev_data.join("c13:94"),
            "E:ID_INPUT=1\nE:ID_INPUT_MOUSE=1\nE:ID_BUS=usb\nE:MOUSE_DPI=400@1000 *1600@1000 3200@1000\n",
        )
        .unwrap();
    }

    /// Hyprland's names; a name with a control character Hyprland keeps
    /// (a NUL, an escape, DEL, a C1 one) is none, never handed over.
    #[test]
    fn the_names_are_hyprland_s() {
        let name = |text: &str| hypr_name(text).expect("a name");
        assert_eq!(
            name("VEN_06CB:00 06CB:CFF9 Touchpad"),
            "ven_06cb:00-06cb:cff9-touchpad"
        );
        assert_eq!(
            name("Apple Inc. Magic Trackpad"),
            "apple-inc.-magic-trackpad"
        );
        assert_eq!(name("PS/2 Generic Mouse"), "ps/2-generic-mouse");
        assert_eq!(name("a,b\nc"), "a-b-c");
        // Only ASCII is lowercased, as Hyprland does.
        assert_eq!(name("Écran Tactile"), "Écran-tactile");
        // A quote and a backslash are a name's own: quoted when handed over.
        assert_eq!(name("Pad \"x\\y\""), "pad-\"x\\y\"");
        for hostile in ["a\0b", "a\u{1b}[2Jb", "a\u{7f}", "a\u{85}", "a\tb", "a\rb"] {
            assert_eq!(hypr_name(hostile), None, "{hostile:?}");
        }
    }

    /// A touchpad whose /proc name holds a quote, a backslash, a newline
    /// and a NUL has no name for Hyprland: listed, never measurable.
    #[test]
    fn a_hostile_device_name_is_never_measurable() {
        let dir = tempfile::tempdir().unwrap();
        let roots = fixture(dir.path());
        let mut proc = std::fs::read_to_string(&roots.proc_devices).unwrap();
        proc.push_str("I: Bus=0018 Vendor=1 Product=2 Version=1\nN: Name=\"Evil \\\"pad\\\\ \0x\"\nH: Handlers=event40 \nB: PROP=5\n\n");
        std::fs::write(&roots.proc_devices, proc).unwrap();
        let sys = roots.sys_class_input.join("event40");
        std::fs::create_dir_all(&sys).unwrap();
        std::fs::write(sys.join("dev"), "13:104\n").unwrap();
        std::fs::write(
            roots.udev_data.join("c13:104"),
            "E:ID_INPUT=1\nE:ID_INPUT_TOUCHPAD=1\nE:ID_INPUT_WIDTH_MM=100\nE:ID_INTEGRATION=internal\n",
        )
        .unwrap();
        let devices = scan(&roots);
        let evil = devices
            .touchpads()
            .find(|device| device.event == "event40")
            .expect("listed");
        assert_eq!(evil.hypr_name, None);
        assert!(!evil.measurable());
        assert_eq!(evil.unique_name(), None);
    }

    /// Each node is what udev says it is; the fitted touchpad, the
    /// Bluetooth one, the clickpads, the widths; none of the four nodes
    /// that call themselves a mouse is an external one.
    #[test]
    fn the_devices_are_classified_as_udev_says() {
        let dir = tempfile::tempdir().unwrap();
        let roots = fixture(dir.path());
        let devices = scan(&roots);
        assert!(devices.known);
        let names: Vec<(&str, Kind)> = devices
            .list
            .iter()
            .map(|device| (device.hypr_name.as_deref().unwrap(), device.kind))
            .collect();
        assert_eq!(
            names,
            [
                ("ven_06cb:00-06cb:cff9-touchpad", Kind::Touchpad),
                ("ven_06cb:00-06cb:cff9-mouse", Kind::Mouse),
                ("apple-inc.-magic-trackpad", Kind::Touchpad),
                ("ps/2-generic-mouse", Kind::Mouse),
                ("keyd-virtual-pointer", Kind::Mouse),
                ("ydotoold-virtual-device", Kind::Mouse),
                ("ydotoold-virtual-device", Kind::Other),
                ("ftsc1000:00-2808:3dc2", Kind::Touchscreen),
            ]
        );
        let internal = &devices.list[0];
        assert!(internal.is_internal_touchpad() && internal.clickpad && internal.measurable());
        assert_eq!(internal.width_mm, Some(115.0));
        // udev's bus only: the fixture's internal touchpad has none.
        assert_eq!(internal.bus, None);
        let magic = devices.touchpad("apple-inc.-magic-trackpad").unwrap();
        assert!(!magic.is_internal_touchpad() && magic.clickpad && magic.measurable());
        assert!(magic.is_external_touchpad());
        assert_eq!(magic.integration, Some(Integration::External));
        // keyd's pointer is on USB for the kernel, on no bus for udev.
        let keyd = &devices.list[4];
        assert_eq!(keyd.bus, None);
        assert!(!keyd.is_external_mouse());
        assert!(!devices.has_external_mouse(), "no USB or Bluetooth mouse");
        assert!(devices.has_touchpad() && devices.has_clickpad() && devices.has_touchscreen());
        assert!(!devices.has_tablet());
        // Turning the touchpads off turns the Magic Trackpad off too: no
        // other pointer is left.
        assert!(!devices.has_other_pointer());
        // ydotoold: a keyboard and a pointer on one node, and a keyboard
        // of the same name: three devices under one name.
        assert_eq!(devices.list[5].same_name, 3);
        assert!(devices.list[5].keys);
        assert_eq!(devices.list[5].unique_name(), None);
        assert_eq!(devices.mouse_dpi(), None);
        assert_eq!(devices.base_dpi(), 1000);
    }

    /// A USB mouse plugged in is an external mouse with its dpi: libinput
    /// reads the one marked `*`, else the last; the base's curves the first
    /// number. An external mouse's dpi comes before a fitted one's.
    #[test]
    fn a_usb_mouse_is_external_with_its_dpi() {
        let dir = tempfile::tempdir().unwrap();
        let roots = fixture(dir.path());
        plug_usb_mouse(&roots);
        let devices = scan(&roots);
        assert!(devices.has_external_mouse());
        assert!(devices.has_other_pointer());
        assert_eq!(devices.mouse_dpi(), Some(1600));
        assert_eq!(devices.base_dpi(), 400);
        assert_eq!(mouse_dpi("800@125"), Some(800));
        assert_eq!(mouse_dpi("400@125 800@125"), Some(800));
        assert_eq!(mouse_dpi("bad"), None);
        assert_eq!(mouse_dpi("50@125"), None);
        assert_eq!(base_dpi("*1600@125 3200@125"), Some(1600));
        assert_eq!(base_dpi("800"), Some(800));
        assert_eq!(base_dpi("x"), None);
        // A fitted mouse with a dpi comes after the USB one.
        let mut fitted = devices.clone();
        let mut ps2 = fitted.list[3].clone();
        ps2.base_dpi = Some(900);
        ps2.dpi = Some(900);
        fitted.list.insert(0, ps2);
        assert_eq!(fitted.base_dpi(), 400);
        fitted.list.retain(|device| !device.is_external_mouse());
        assert_eq!(fitted.base_dpi(), 900);
    }

    /// Without the touchpads but the fitted one and virtual pointers, no
    /// other pointer is left.
    #[test]
    fn the_fitted_touchpad_alone_leaves_no_other_pointer() {
        let devices = Devices {
            list: vec![
                Device {
                    name: "Touchpad".into(),
                    hypr_name: Some("touchpad".into()),
                    event: "event1".into(),
                    kind: Kind::Touchpad,
                    mouse: false,
                    integration: Some(Integration::Internal),
                    bus: Some("i2c".into()),
                    clickpad: true,
                    width_mm: Some(100.0),
                    dpi: None,
                    base_dpi: None,
                    keys: false,
                    declared: Declared::default(),
                    same_name: 1,
                },
                Device {
                    name: "keyd virtual pointer".into(),
                    hypr_name: Some("keyd-virtual-pointer".into()),
                    event: "event2".into(),
                    kind: Kind::Mouse,
                    mouse: true,
                    integration: None,
                    bus: None,
                    clickpad: false,
                    width_mm: None,
                    dpi: None,
                    base_dpi: None,
                    keys: false,
                    declared: Declared::default(),
                    same_name: 1,
                },
            ],
            known: true,
        };
        assert!(!devices.has_other_pointer());
    }

    /// Missing files: nothing known; a node udev hasn't written yet is
    /// left out.
    #[test]
    fn what_cannot_be_read_is_left_out() {
        let dir = tempfile::tempdir().unwrap();
        let roots = Roots::under(dir.path());
        assert_eq!(scan(&roots), Devices::default());
        let roots = fixture(dir.path());
        std::fs::remove_file(roots.udev_data.join("c13:90")).unwrap();
        let devices = scan(&roots);
        assert!(devices.touchpad("apple-inc.-magic-trackpad").is_none());
        assert_eq!(devices.list.len(), 7);
    }

    /// Adds a node to `roots`' lists: `number` its device number, `udev`
    /// what udev says of it, `caps` the `B:` lines the kernel lists.
    pub(crate) fn plug(roots: &Roots, event: &str, number: &str, udev: &str, caps: &str) {
        let mut proc = std::fs::read_to_string(&roots.proc_devices).unwrap_or_default();
        proc.push_str(&format!(
            "I: Bus=0003 Vendor=1 Product=2 Version=1\nN: Name=\"Node {event}\"\nH: Handlers=mouse0 {event} \nB: PROP=0\n{caps}\n\n"
        ));
        std::fs::create_dir_all(roots.proc_devices.parent().unwrap()).unwrap();
        std::fs::write(&roots.proc_devices, proc).unwrap();
        let sys = roots.sys_class_input.join(event);
        std::fs::create_dir_all(&sys).unwrap();
        std::fs::write(sys.join("dev"), format!("{number}\n")).unwrap();
        std::fs::create_dir_all(&roots.udev_data).unwrap();
        std::fs::write(roots.udev_data.join(format!("c{number}")), udev).unwrap();
    }

    const USB_MOUSE: &str = "E:ID_INPUT=1\nE:ID_INPUT_MOUSE=1\nE:ID_BUS=usb\n";
    const VIRTUAL_MOUSE: &str = "E:ID_INPUT=1\nE:ID_INPUT_MOUSE=1\nE:ID_BUS=\n";

    /// What the kernel prints for a mask is read from its last word up;
    /// a bit past the words, an empty mask and a word that isn't
    /// hexadecimal (or is too wide) set nothing, and nothing panics.
    #[test]
    fn a_kernel_mask_is_read_word_by_word() {
        let keys = mask("1f0000 0 0 0 0");
        assert_eq!(keys, [0x1f0000, 0, 0, 0, 0]);
        let set: Vec<usize> = (0..400).filter(|&bit| mask_bit(&keys, bit)).collect();
        assert_eq!(set, [272, 273, 274, 275, 276]);
        assert!(mask_bit(&mask("1943"), REL_HWHEEL));
        assert!(!mask_bit(&mask("3"), REL_HWHEEL));
        assert!(mask_bit(&mask("1 0"), 64), "the first word's lowest bit");
        for nothing in ["", "   ", "zz", "1f0000 0 x 0", "1ffffffffffffffff 0"] {
            assert_eq!(mask(nothing), Vec::<u64>::new(), "{nothing:?}");
            assert!(!mask_bit(&mask(nothing), 0), "{nothing:?}");
        }
        assert!(!mask_bit(&[], 275));
        assert!(!mask_bit(&[u64::MAX], 64));
    }

    /// A mouse with five buttons and a wheel that tilts declares the
    /// buttons 275 and 276 and the horizontal wheel; a three-button mouse
    /// with an ordinary wheel declares none.
    #[test]
    fn a_mouse_declares_its_extra_buttons_and_wheel() {
        let dir = tempfile::tempdir().unwrap();
        let roots = Roots::under(dir.path());
        plug(
            &roots,
            "event1",
            "13:65",
            USB_MOUSE,
            "B: EV=17\nB: KEY=1f0000 0 0 0 0\nB: REL=1943",
        );
        let devices = scan(&roots);
        let five_buttons = Declared {
            buttons: [true, true, false, false, false],
            horizontal_wheel: true,
        };
        assert_eq!(devices.list[0].declared, five_buttons);
        assert_eq!(devices.declared_by_mice(), five_buttons);

        let dir = tempfile::tempdir().unwrap();
        let roots = Roots::under(dir.path());
        plug(
            &roots,
            "event1",
            "13:65",
            USB_MOUSE,
            "B: EV=17\nB: KEY=70000 0 0 0 0\nB: REL=3",
        );
        let devices = scan(&roots);
        assert_eq!(devices.list[0].declared, Declared::default());
        assert_eq!(devices.declared_by_mice(), Declared::default());

        // A node that lists neither mask declares nothing.
        let dir = tempfile::tempdir().unwrap();
        let roots = Roots::under(dir.path());
        plug(&roots, "event1", "13:65", USB_MOUSE, "B: EV=17");
        assert_eq!(scan(&roots).declared_by_mice(), Declared::default());
    }

    /// A virtual pointer has no bus: it may declare every button, none is
    /// there. A touchpad, a touchscreen and a tablet aren't mice either.
    #[test]
    fn what_is_no_real_mouse_declares_nothing_that_counts() {
        let dir = tempfile::tempdir().unwrap();
        let roots = Roots::under(dir.path());
        let caps = "B: EV=17\nB: KEY=ff0000 0 0 0 0\nB: REL=1943";
        plug(&roots, "event1", "13:65", VIRTUAL_MOUSE, caps);
        plug(
            &roots,
            "event2",
            "13:66",
            "E:ID_INPUT=1\nE:ID_INPUT_TOUCHPAD=1\nE:ID_BUS=i2c\n",
            caps,
        );
        plug(
            &roots,
            "event3",
            "13:67",
            "E:ID_INPUT=1\nE:ID_INPUT_TOUCHSCREEN=1\nE:ID_BUS=usb\n",
            caps,
        );
        plug(
            &roots,
            "event4",
            "13:68",
            "E:ID_INPUT=1\nE:ID_INPUT_TABLET=1\nE:ID_BUS=usb\n",
            caps,
        );
        plug(
            &roots,
            "event5",
            "13:69",
            "E:ID_INPUT=1\nE:ID_INPUT_KEYBOARD=1\nE:ID_BUS=usb\n",
            caps,
        );
        let devices = scan(&roots);
        assert_eq!(devices.list.len(), 5);
        assert!(devices.list[0]
            .declared
            .buttons
            .iter()
            .all(|&button| button));
        assert_eq!(devices.declared_by_mice(), Declared::default());
    }

    /// Several mice: what any of them declares, together.
    #[test]
    fn the_mice_declare_together() {
        let dir = tempfile::tempdir().unwrap();
        let roots = Roots::under(dir.path());
        // 276 and 277; no horizontal wheel.
        plug(
            &roots,
            "event1",
            "13:65",
            USB_MOUSE,
            "B: KEY=330000 0 0 0 0\nB: REL=3",
        );
        // 274 (not offered), 275 and 279; a horizontal wheel.
        plug(
            &roots,
            "event2",
            "13:66",
            "E:ID_INPUT=1\nE:ID_INPUT_MOUSE=1\nE:ID_BUS=bluetooth\n",
            "B: KEY=8c0000 0 0 0 0\nB: REL=40",
        );
        let declared = scan(&roots).declared_by_mice();
        assert_eq!(declared.buttons, [true, true, true, false, true]);
        assert!(declared.horizontal_wheel);
    }

    /// No mouse, no list read or no file: nothing is declared.
    #[test]
    fn no_mouse_declares_nothing() {
        let dir = tempfile::tempdir().unwrap();
        let roots = fixture(dir.path());
        assert_eq!(scan(&roots).declared_by_mice(), Declared::default());
        assert_eq!(Devices::default().declared_by_mice(), Declared::default());
    }
}
