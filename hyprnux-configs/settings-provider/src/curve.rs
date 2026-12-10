// Twin: Settings' `src/hyprland_input/curve.rs`, copied
// whole; the page draws its graph with that one, the utility writes
// `input.lua` with this one. The authority both follow is
// `docs/input-vectors.json`: a change to the
// formula goes there first, then to both copies.

//! Pointer acceleration, computed: the choices of the Mouse and Touchpad
//! pages (Aucune … Sur mesure), the curve each one writes in `input.lua`,
//! and the graph the `accel_curve` control draws. Pure math: one place for
//! the presets, the editor's interpolation and the graph, so the page, the
//! file and the picture never disagree.
//!
//! **Units.** A mouse's speed is in counts per millisecond of a 1000 dpi
//! mouse (`u/ms`); a touchpad's in millimetres per millisecond (`mm/ms`).
//! A curve's points are always the pointer's speed in logical pixels per
//! millisecond: a mouse without acceleration moves one pixel per count, a
//! touchpad without acceleration [`TOUCHPAD_FLAT_PX_PER_MM`] pixels per
//! millimetre (libinput's flat touchpad profile at speed 0).
//!
//! **What Hyprland receives.** The base's consumer of `input.lua` turns a
//! curve into libinput's `custom` profile with one formula, ported here
//! exactly ([`mouse_profile`], [`touchpad_profile`] and the others, with
//! the cases of `hyprnux-configs/docs/input-vectors.json` as their tests):
//! the step scaled to the device (× dpi / 1000 for a mouse, × the measured
//! resolution in units per mm for a touchpad), the points × `2^speed`
//! (libinput ignores the speed with a custom curve), every number
//! `%.4f`. The graph draws that text, read back as libinput reads it
//! ([`Received`]): the curve drawn is the curve Hyprland gets.
//!
//! **Gain.** What the graph and the editor show: how much farther the
//! pointer goes than with no acceleration at speed 0 (×1), for the same
//! hand movement. A curve's gain at speed `v` is its point over `v` divided
//! by the flat profile's.

/// The kind of pointing device a curve is for.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Device {
    Mouse,
    Touchpad,
}

impl Device {
    /// The device a control's `device` word names.
    pub fn from_word(word: &str) -> Option<Self> {
        match word {
            "mouse" => Some(Self::Mouse),
            "touchpad" => Some(Self::Touchpad),
            _ => None,
        }
    }

    /// One cm/s of hand speed in this device's units.
    pub fn per_cm_s(self) -> f64 {
        match self {
            Self::Mouse => MOUSE_UNITS_PER_CM_S,
            Self::Touchpad => 0.01,
        }
    }

    /// The distance between two points of a written curve, in this
    /// device's units.
    pub fn step(self) -> f64 {
        match self {
            Self::Mouse => 0.5,
            Self::Touchpad => 0.1,
        }
    }

    /// The hand speeds, in cm/s, of the editor's five handles.
    pub fn handle_speeds(self) -> [f64; HANDLES] {
        match self {
            Self::Mouse => [0.5, 2.5, 10.0, 25.0, 50.0],
            Self::Touchpad => [0.5, 2.0, 5.0, 15.0, 40.0],
        }
    }

    /// The fastest hand speed the graph shows, in cm/s.
    pub fn graph_max_cm_s(self) -> f64 {
        match self {
            Self::Mouse => 60.0,
            Self::Touchpad => 50.0,
        }
    }

    /// The pointer's speed without acceleration at speed 0, in pixels per
    /// cm of hand movement: what a gain of ×1 is (a mouse of 1000 dpi).
    pub fn flat_px_per_cm(self) -> f64 {
        match self {
            Self::Mouse => 1000.0 / 2.54,
            Self::Touchpad => TOUCHPAD_FLAT_PX_PER_MM * 10.0,
        }
    }
}

/// Counts per ms of a 1000 dpi mouse for 1 cm/s.
pub const MOUSE_UNITS_PER_CM_S: f64 = 1000.0 / 2540.0;

/// A touchpad without acceleration at speed 0: libinput's flat profile
/// (0.2968 per unit of a 1000 dpi device) in pixels per millimetre.
pub const TOUCHPAD_FLAT_PX_PER_MM: f64 = 0.2968 * 1000.0 / 25.4;

/// How many points a written curve has: libinput takes at most 64.
pub const POINTS: usize = 64;

/// How many handles the editor has.
pub const HANDLES: usize = 5;

/// The lowest and highest gain a handle takes.
pub const GAIN_RANGE: (f64, f64) = (0.1, 5.0);

/// The dpi assumed for a mouse nobody gave one: libinput's own.
pub const DEFAULT_DPI: f64 = 1000.0;

/// One choice of the Acceleration setting.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Profile {
    /// No acceleration (libinput's flat profile).
    None,
    /// libinput's own adaptive profile.
    Standard,
    Soft,
    Progressive,
    Precise,
    /// The person's own handles.
    Custom,
}

impl Profile {
    /// Every choice, in the order the pages offer them.
    pub const ALL: [Self; 6] = [
        Self::None,
        Self::Standard,
        Self::Soft,
        Self::Progressive,
        Self::Precise,
        Self::Custom,
    ];

    /// The presets Settings computes.
    pub const PRESETS: [Self; 3] = [Self::Soft, Self::Progressive, Self::Precise];

    pub fn word(self) -> &'static str {
        match self {
            Self::None => "none",
            Self::Standard => "standard",
            Self::Soft => "soft",
            Self::Progressive => "progressive",
            Self::Precise => "precise",
            Self::Custom => "custom",
        }
    }

    pub fn from_word(word: &str) -> Option<Self> {
        Self::ALL.into_iter().find(|profile| profile.word() == word)
    }

    /// Whether `input.lua` carries a curve for it: every choice but None
    /// and Standard, which are libinput's own profiles.
    pub fn has_curve(self) -> bool {
        !matches!(self, Self::None | Self::Standard)
    }
}

fn smoothstep(t: f64) -> f64 {
    let t = t.clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

/// A preset's gain for a mouse at `v` u/ms.
fn mouse_preset(profile: Profile, v: f64) -> Option<f64> {
    Some(match profile {
        Profile::Soft => 1.0 + 0.6 * (1.0 - (-v / 6.0).exp()),
        Profile::Progressive => 0.6 + 2.4 * (v * v / (v * v + 64.0)),
        Profile::Precise => 0.8 + 0.6 * smoothstep((v - 2.0) / 13.0),
        _ => return None,
    })
}

/// The touchpad presets are the mouse's shapes over the same hand speeds,
/// scaled so Soft equals Standard's plateau (×0.9) at 5 cm/s.
fn touchpad_scale() -> f64 {
    let at = 5.0 * MOUSE_UNITS_PER_CM_S;
    0.9 / mouse_preset(Profile::Soft, at).expect("a preset")
}

/// A preset's gain for `device` at `v` (its units); `None` for a choice
/// that isn't a preset.
pub fn preset_gain(device: Device, profile: Profile, v: f64) -> Option<f64> {
    match device {
        Device::Mouse => mouse_preset(profile, v),
        Device::Touchpad => {
            let hand = v / device.per_cm_s() * MOUSE_UNITS_PER_CM_S;
            mouse_preset(profile, hand).map(|gain| gain * touchpad_scale())
        }
    }
}

/// A preset's gains at the editor's handles ("Start from").
pub fn preset_handles(device: Device, profile: Profile) -> Option<[f64; HANDLES]> {
    let speeds = device.handle_speeds();
    let mut gains = [0.0; HANDLES];
    for (gain, speed) in gains.iter_mut().zip(speeds) {
        let raw = preset_gain(device, profile, speed * device.per_cm_s())?;
        *gain = (raw * 1000.0).round() / 1000.0;
    }
    Some(gains)
}

/// The handles the editor starts from for `profile`: a preset's own, Soft's
/// for None and Standard (and for Custom with none saved).
pub fn starting_handles(device: Device, profile: Profile) -> [f64; HANDLES] {
    preset_handles(device, profile)
        .or_else(|| preset_handles(device, Profile::Soft))
        .expect("Soft is a preset")
}

/// Handles as the store holds them: five finite gains within
/// [`GAIN_RANGE`], `None` for anything else.
pub fn handles_of(value: &serde_json::Value) -> Option<[f64; HANDLES]> {
    let items = value.as_array()?;
    if items.len() != HANDLES {
        return None;
    }
    let mut gains = [0.0; HANDLES];
    for (gain, item) in gains.iter_mut().zip(items) {
        let number = item.as_f64().filter(|n| n.is_finite())?;
        if !(GAIN_RANGE.0..=GAIN_RANGE.1).contains(&number) {
            return None;
        }
        *gain = (number * 1000.0).round() / 1000.0;
    }
    Some(gains)
}

/// A monotone cubic through the handles (Fritsch-Carlson), over the
/// pointer's speed: from (0, 0) through each handle's `(v, v × gain)`, then
/// straight on at the last handle's gain. The pointer never slows down
/// when the hand speeds up: a handle set below the one before it is raised
/// to it.
#[derive(Debug, Clone, PartialEq)]
pub struct Spline {
    xs: Vec<f64>,
    ys: Vec<f64>,
    slopes: Vec<f64>,
    tail: f64,
}

impl Spline {
    pub fn new(device: Device, handles: &[f64; HANDLES]) -> Self {
        let mut xs = vec![0.0];
        let mut ys = vec![0.0];
        for (speed, gain) in device.handle_speeds().iter().zip(handles) {
            let x = speed * device.per_cm_s();
            let y = (x * gain).max(*ys.last().expect("one point"));
            xs.push(x);
            ys.push(y);
        }
        let n = xs.len();
        let deltas: Vec<f64> = (0..n - 1)
            .map(|i| (ys[i + 1] - ys[i]) / (xs[i + 1] - xs[i]))
            .collect();
        let mut slopes = vec![0.0; n];
        slopes[0] = deltas[0];
        slopes[n - 1] = deltas[n - 2];
        for i in 1..n - 1 {
            slopes[i] = if deltas[i - 1] * deltas[i] <= 0.0 {
                0.0
            } else {
                (deltas[i - 1] + deltas[i]) / 2.0
            };
        }
        // Fritsch-Carlson: keep each piece monotone.
        for i in 0..n - 1 {
            if deltas[i] == 0.0 {
                slopes[i] = 0.0;
                slopes[i + 1] = 0.0;
                continue;
            }
            let a = slopes[i] / deltas[i];
            let b = slopes[i + 1] / deltas[i];
            let norm = a * a + b * b;
            if norm > 9.0 {
                let t = 3.0 / norm.sqrt();
                slopes[i] = t * a * deltas[i];
                slopes[i + 1] = t * b * deltas[i];
            }
        }
        let tail = ys[n - 1] / xs[n - 1];
        Self {
            xs,
            ys,
            slopes,
            tail,
        }
    }

    /// The pointer's speed for the hand's `v` (the device's units, a
    /// mouse's pixels: the touchpad's are scaled by [`point`]).
    pub fn output(&self, v: f64) -> f64 {
        let n = self.xs.len();
        if v <= 0.0 {
            return 0.0;
        }
        if v >= self.xs[n - 1] {
            return self.tail * v;
        }
        let i = self
            .xs
            .windows(2)
            .position(|pair| v <= pair[1])
            .expect("within the handles");
        let h = self.xs[i + 1] - self.xs[i];
        let t = (v - self.xs[i]) / h;
        let (t2, t3) = (t * t, t * t * t);
        (2.0 * t3 - 3.0 * t2 + 1.0) * self.ys[i]
            + (t3 - 2.0 * t2 + t) * h * self.slopes[i]
            + (-2.0 * t3 + 3.0 * t2) * self.ys[i + 1]
            + (t3 - t2) * h * self.slopes[i + 1]
    }

    /// Its gain at `v`.
    pub fn gain(&self, v: f64) -> f64 {
        if v <= 0.0 {
            // The first piece's slope at 0.
            return self.slopes[0];
        }
        self.output(v) / v
    }
}

/// A curve as `input.lua` writes it: the step and the points, in the
/// units of the module doc.
#[derive(Debug, Clone, PartialEq)]
pub struct FileCurve {
    pub step: f64,
    pub points: Vec<f64>,
}

/// The point at `v`: the pointer's speed in pixels per ms.
fn point(device: Device, gain: f64, v: f64) -> f64 {
    let px = match device {
        Device::Mouse => v * gain,
        Device::Touchpad => v * gain * TOUCHPAD_FLAT_PX_PER_MM,
    };
    (px * 10000.0).round() / 10000.0
}

/// The curve `input.lua` carries for `profile` (`None` for None and
/// Standard): [`POINTS`] points from 0, one [`Device::step`] apart, rising.
pub fn file_curve(device: Device, profile: Profile, handles: &[f64; HANDLES]) -> Option<FileCurve> {
    if !profile.has_curve() {
        return None;
    }
    let step = device.step();
    let spline = Spline::new(device, handles);
    let mut points = Vec::with_capacity(POINTS);
    for i in 0..POINTS {
        let v = i as f64 * step;
        let gain = match preset_gain(device, profile, v) {
            Some(gain) => gain,
            None => spline.gain(v),
        };
        let p = if i == 0 { 0.0 } else { point(device, gain, v) };
        let last = points.last().copied().unwrap_or(0.0);
        // Rising, even after rounding.
        points.push(if i == 0 { 0.0 } else { p.max(last + 0.0001) });
    }
    Some(FileCurve { step, points })
}

/// A number as the base writes it: Lua's `string.format("%.4f")`.
pub fn fmt4(value: f64) -> String {
    format!("{value:.4}")
}

/// The base's `points_text`: the step kept within 0.0001 to 10000, each
/// point capped at 10000, every number [`fmt4`], one space apart.
pub fn points_text(step: f64, points: &[f64]) -> String {
    let mut out = vec![fmt4(step.clamp(0.0001, 10000.0))];
    out.extend(points.iter().map(|point| fmt4(point.min(10000.0))));
    out.join(" ")
}

/// The points times `2^speed`, as the base scales them.
fn scaled(points: &[f64], speed: f64) -> Vec<f64> {
    let factor = 2f64.powf(speed);
    points.iter().map(|point| point * factor).collect()
}

/// The mouse's `accel_profile` for a curve: `custom <step × dpi / 1000>
/// <points × 2^speed>`.
pub fn mouse_profile(curve: &FileCurve, speed: f64, dpi: f64) -> String {
    format!(
        "custom {}",
        points_text(curve.step * dpi / 1000.0, &scaled(&curve.points, speed))
    )
}

/// A measured touchpad's `accel_profile` for a curve: `custom <step ×
/// resolution> <points × 2^speed>`.
pub fn touchpad_profile(curve: &FileCurve, speed: f64, resolution: f64) -> String {
    format!(
        "custom {}",
        points_text(curve.step * resolution, &scaled(&curve.points, speed))
    )
}

/// No acceleration with an accelerated wheel: a constant factor on the
/// raw counts, what the flat profile does on a mouse.
pub fn none_wheel_profile(speed: f64) -> String {
    format!(
        "custom {}",
        points_text(1.0, &[0.0, (1.0 + speed).max(0.005)])
    )
}

/// Standard with an accelerated wheel: libinput's adaptive mouse profile at
/// `speed`, sampled every 0.05 u/ms over 64 points on the raw counts,
/// without its averaging.
pub fn standard_profile(speed: f64) -> String {
    let threshold = (0.4 - 0.25 * speed).max(0.2);
    let max_accel = 2.0 + 1.5 * speed;
    let incline = 1.1 + 0.75 * speed;
    let points: Vec<f64> = (0..64)
        .map(|i| {
            let v = i as f64 * 0.05;
            let factor = if v < 0.07 {
                10.0 * v + 0.3
            } else if v < threshold {
                1.0
            } else {
                1.0 + incline * (v - threshold)
            };
            v * max_accel.min(factor)
        })
        .collect();
    format!("custom {}", points_text(0.05, &points))
}

/// The wheel's `scroll_points` at intensity `a` (the base writes it; the
/// graph draws the pointer, not the wheel: Settings checks it against the
/// base's cases): a gain of 1 up to 18 u/ms
/// (the first notch after a pause reads 120 / 7 ms), then 1 + 3a(1 −
/// e^(−(v − 18) / 30)); 32 points every 6 u/ms.
#[cfg(test)]
pub fn wheel_points(a: f64) -> String {
    let points: Vec<f64> = (0..32)
        .map(|i| {
            let v = f64::from(i * 6);
            let gain = if v > 18.0 {
                1.0 + 3.0 * a * (1.0 - (-(v - 18.0) / 30.0).exp())
            } else {
                1.0
            };
            v * gain
        })
        .collect();
    points_text(6.0, &points)
}

/// A measured touchpad's `scroll_points` with a curve: two-finger scrolling
/// at the adaptive profile's speed, factor 0.9 × 0.2968 × 39.37 / resolution
/// (checked against the base's cases, as [`wheel_points`]).
#[cfg(test)]
pub fn touchpad_scroll_points(resolution: f64) -> String {
    points_text(1.0, &[0.0, 0.9 * 0.2968 * 39.37 / resolution])
}

/// A `custom` profile as libinput reads it: the step and the points, in
/// the device's units per ms and the pointer's pixels per ms.
#[derive(Debug, Clone, PartialEq)]
pub struct Received {
    pub step: f64,
    pub points: Vec<f64>,
}

impl Received {
    /// The numbers of `custom <step> <points…>`; `None` for anything else.
    pub fn parse(profile: &str) -> Option<Self> {
        let mut numbers = profile.strip_prefix("custom ")?.split(' ');
        let step: f64 = numbers.next()?.parse().ok()?;
        let points: Vec<f64> = numbers.map(str::parse).collect::<Result<_, _>>().ok()?;
        (step > 0.0 && points.len() >= 2).then_some(Self { step, points })
    }

    /// The pointer's speed for `speed_in` device units per ms: libinput's
    /// linear interpolation between two points, the last two carried on
    /// beyond them (`filter-custom.c`).
    pub fn output(&self, speed_in: f64) -> f64 {
        if speed_in <= 0.0 {
            return 0.0;
        }
        let i = ((speed_in / self.step) as usize).min(self.points.len() - 2);
        let (x0, x1) = (self.step * i as f64, self.step * (i + 1) as f64);
        let (y0, y1) = (self.points[i], self.points[i + 1]);
        (y0 * (x1 - speed_in) + y1 * (speed_in - x0)) / self.step
    }
}

/// libinput's adaptive mouse profile: its factor at `v` (u/ms of a
/// 1000 dpi mouse, after its own dpi normalization) and speed `s`.
pub fn adaptive_mouse(v: f64, s: f64) -> f64 {
    let threshold = (0.4 - 0.25 * s).max(0.2);
    let max = 2.0 + 1.5 * s;
    let incline = 1.1 + 0.75 * s;
    let factor = if v < 0.07 {
        10.0 * v + 0.3
    } else if v < threshold {
        1.0
    } else {
        1.0 + incline * (v - threshold)
    };
    factor.min(max)
}

/// libinput's adaptive touchpad profile, against its flat one at speed 0:
/// its factor at `mm_s` (millimetres per second) and speed `s`.
pub fn adaptive_touchpad(mm_s: f64, s: f64) -> f64 {
    let factor = if mm_s < 7.0 {
        (0.1 * mm_s + 0.3).min(0.9)
    } else if mm_s < 130.0 {
        0.9
    } else {
        let v = mm_s.min(520.0);
        0.0025 * (v / 130.0) * (v - 130.0) + 0.9
    };
    factor * ((s + 1.0).max(0.0).powf(2.38) * 0.95 + 0.05)
}

/// What the graph draws for one setting of a device.
#[derive(Debug, Clone, PartialEq)]
pub struct Model {
    pub device: Device,
    pub profile: Profile,
    /// The speed setting, -1 to 1.
    pub speed: f64,
    pub handles: [f64; HANDLES],
    /// The dpi a mouse's curves are computed for: the person's, else the
    /// one the base takes (the first mouse udev gives one for, an external
    /// one first), else [`DEFAULT_DPI`].
    pub dpi: f64,
    /// The dpi libinput's Standard normalizes with: the device's own, else
    /// [`DEFAULT_DPI`].
    pub device_dpi: f64,
    /// A mouse's wheel acceleration, 0 to 1: with one, None and Standard
    /// are given to Hyprland as curves too.
    pub wheel: f64,
    /// The touchpad's measured resolution, units per mm: a curve applies
    /// only once it is known, Standard until then.
    pub resolution: Option<f64>,
}

impl Model {
    /// A mouse's or a touchpad's model with nothing but `profile` set.
    pub fn of(device: Device, profile: Profile) -> Self {
        Self {
            device,
            profile,
            speed: 0.0,
            handles: starting_handles(device, profile),
            dpi: DEFAULT_DPI,
            device_dpi: DEFAULT_DPI,
            wheel: 0.0,
            resolution: None,
        }
    }

    /// The `custom` profile Hyprland receives for this setting, as the
    /// base writes it; `None` while it receives a profile of libinput's
    /// own (`flat`, `adaptive`).
    pub fn received_text(&self) -> Option<String> {
        let s = self.speed.clamp(-1.0, 1.0);
        let curve = file_curve(self.device, self.profile, &self.handles);
        match (self.device, curve) {
            (Device::Mouse, Some(curve)) => Some(mouse_profile(&curve, s, self.dpi)),
            (Device::Mouse, None) if self.wheel > 0.0 => Some(match self.profile {
                Profile::None => none_wheel_profile(s),
                _ => standard_profile(s),
            }),
            (Device::Touchpad, Some(curve)) => self
                .resolution
                .map(|resolution| touchpad_profile(&curve, s, resolution)),
            _ => None,
        }
    }

    /// [`Self::received_text`] read back as libinput reads it.
    pub fn received(&self) -> Option<Received> {
        Received::parse(&self.received_text()?)
    }

    /// The profile that applies: a touchpad's curve waits for its
    /// measurement under Standard.
    pub fn applied_profile(&self) -> Profile {
        match (self.device, self.profile.has_curve(), self.resolution) {
            (Device::Touchpad, true, None) => Profile::Standard,
            _ => self.profile,
        }
    }

    /// The gain at a hand speed of `cm_s`: how much farther the pointer
    /// goes than with a 1000 dpi mouse (or a touchpad) without
    /// acceleration at speed 0. A curve's is read from what Hyprland
    /// receives.
    pub fn gain(&self, cm_s: f64) -> f64 {
        let s = self.speed.clamp(-1.0, 1.0);
        let flat = (1.0 + s).max(0.005);
        // At a standstill, the gain of the slowest movement.
        let v = (cm_s * self.device.per_cm_s()).max(1e-9);
        if let Some(received) = self.received() {
            let (units, unaccelerated) = match self.device {
                Device::Mouse => (v * self.dpi / DEFAULT_DPI, v),
                Device::Touchpad => (
                    v * self.resolution.unwrap_or(1.0),
                    v * TOUCHPAD_FLAT_PX_PER_MM,
                ),
            };
            return received.output(units) / unaccelerated;
        }
        match (self.device, self.applied_profile()) {
            (Device::Mouse, Profile::None) => self.dpi / DEFAULT_DPI * flat,
            (Device::Mouse, _) => {
                let ratio = self.dpi / self.device_dpi;
                ratio * adaptive_mouse(v * ratio, s)
            }
            (Device::Touchpad, Profile::None) => flat,
            (Device::Touchpad, _) => adaptive_touchpad(cm_s * 10.0, s),
        }
    }

    /// The pointer's speed in pixels per second for a hand speed of `cm_s`.
    pub fn pixels_per_second(&self, cm_s: f64) -> f64 {
        cm_s * self.device.flat_px_per_cm() * self.gain(cm_s)
    }

    /// The hand speed in cm/s that moves the pointer `px_s` pixels per
    /// second, within the graph (its end when faster): where the test
    /// area's estimate sits on the curve.
    pub fn hand_speed(&self, px_s: f64) -> f64 {
        let max = self.device.graph_max_cm_s();
        if px_s <= 0.0 {
            return 0.0;
        }
        if self.pixels_per_second(max) <= px_s {
            return max;
        }
        let (mut low, mut high) = (0.0, max);
        for _ in 0..48 {
            let mid = (low + high) / 2.0;
            if self.pixels_per_second(mid) < px_s {
                low = mid;
            } else {
                high = mid;
            }
        }
        (low + high) / 2.0
    }
}

/// The factor a touchpad being measured moves the pointer by, in pixels
/// per unit: a swipe across a touchpad of `width_mm` at about 40 units per
/// mm crosses about 600 pixels.
pub fn measure_factor(width_mm: f64) -> f64 {
    600.0 / (40.0 * width_mm)
}

/// The resolutions a measurement may give, units per mm.
pub const RESOLUTION_RANGE: (f64, f64) = (10.0, 200.0);

/// A touchpad's resolution in units per mm from the pixels each swipe
/// across it moved the pointer by, at `factor` pixels per unit: the
/// median swipe's. `None` with no swipe, or outside [`RESOLUTION_RANGE`].
pub fn resolution_of(swipes_px: &[f64], factor: f64, width_mm: f64) -> Option<f64> {
    if swipes_px.is_empty() || factor <= 0.0 || width_mm <= 0.0 {
        return None;
    }
    let mut each: Vec<f64> = swipes_px
        .iter()
        .filter(|px| px.is_finite())
        .map(|px| px / (factor * width_mm))
        .collect();
    if each.is_empty() {
        return None;
    }
    each.sort_by(f64::total_cmp);
    let mid = each.len() / 2;
    let median = if each.len() % 2 == 1 {
        each[mid]
    } else {
        (each[mid - 1] + each[mid]) / 2.0
    };
    let median = (median * 10.0).round() / 10.0;
    (RESOLUTION_RANGE.0..=RESOLUTION_RANGE.1)
        .contains(&median)
        .then_some(median)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn close(a: f64, b: f64, tolerance: f64) -> bool {
        (a - b).abs() <= tolerance
    }

    /// The mouse presets are the decided formulas: their gains at 1, 4, 10
    /// and 20 u/ms.
    #[test]
    fn the_mouse_presets_have_their_gains() {
        let at = |profile| {
            [1.0, 4.0, 10.0, 20.0]
                .map(|v| (preset_gain(Device::Mouse, profile, v).unwrap() * 100.0).round() / 100.0)
        };
        assert_eq!(at(Profile::Soft), [1.09, 1.29, 1.49, 1.58]);
        assert_eq!(at(Profile::Progressive), [0.64, 1.08, 2.06, 2.67]);
        assert_eq!(at(Profile::Precise), [0.8, 0.84, 1.2, 1.4]);
        assert_eq!(preset_gain(Device::Mouse, Profile::Custom, 1.0), None);
        assert_eq!(preset_gain(Device::Mouse, Profile::Standard, 1.0), None);
    }

    /// The touchpad's Soft equals Standard's plateau at 5 cm/s; the other
    /// presets keep their shape against it.
    #[test]
    fn the_touchpad_presets_meet_standard_at_5_cm_s() {
        let v = 5.0 * Device::Touchpad.per_cm_s();
        let soft = preset_gain(Device::Touchpad, Profile::Soft, v).unwrap();
        assert!(close(soft, adaptive_touchpad(50.0, 0.0), 1e-9), "{soft}");
        let ratio = |profile| {
            preset_gain(Device::Touchpad, profile, v).unwrap()
                / preset_gain(Device::Mouse, profile, 5.0 * MOUSE_UNITS_PER_CM_S).unwrap()
        };
        assert!(close(
            ratio(Profile::Progressive),
            ratio(Profile::Soft),
            1e-9
        ));
    }

    /// libinput's Standard: a mouse's factor reaches ×2 near 3.3 cm/s at
    /// speed 0, a touchpad's plateau is 0.9 from 7 to 130 mm/s.
    #[test]
    fn standard_follows_libinput() {
        assert!(close(adaptive_mouse(1.309, 0.0), 2.0, 0.01));
        assert_eq!(adaptive_mouse(0.2, 0.0), 1.0);
        assert!(close(adaptive_mouse(0.05, 0.0), 0.8, 1e-9));
        assert_eq!(adaptive_mouse(10.0, 1.0), 3.5);
        assert_eq!(adaptive_touchpad(50.0, 0.0), 0.9);
        assert!(close(adaptive_touchpad(5.0, 0.0), 0.8, 1e-9));
        assert!(adaptive_touchpad(300.0, 0.0) > 0.9);
        assert!(close(adaptive_touchpad(50.0, -1.0), 0.045, 1e-9));
    }

    /// The editor's curve goes through every handle, never slows the
    /// pointer down, and keeps the last handle's gain beyond it.
    #[test]
    fn the_spline_goes_through_the_handles_and_rises() {
        let handles = [0.6, 3.0, 0.5, 2.0, 2.4];
        let spline = Spline::new(Device::Mouse, &handles);
        let speeds = Device::Mouse.handle_speeds();
        // The third handle is raised to keep the pointer's speed rising.
        for (at, (speed, gain)) in speeds.iter().zip(handles).enumerate() {
            let v = speed * MOUSE_UNITS_PER_CM_S;
            if at != 2 {
                assert!(
                    close(spline.gain(v), gain, 1e-9),
                    "{at}: {}",
                    spline.gain(v)
                );
            }
        }
        let mut last = 0.0;
        for i in 0..2000 {
            let v = i as f64 * 0.02;
            let out = spline.output(v);
            assert!(out + 1e-12 >= last, "falls at {v}: {out} < {last}");
            last = out;
        }
        let far = 40.0;
        assert!(close(spline.gain(far), 2.4, 1e-9));
        assert_eq!(spline.output(0.0), 0.0);
    }

    /// A written curve: 64 points one step apart, from 0, rising, within
    /// libinput's bounds; the presets' points are their formulas, a custom
    /// one's its handles; None and Standard write none.
    #[test]
    fn a_written_curve_has_64_rising_points_within_bounds() {
        for device in [Device::Mouse, Device::Touchpad] {
            for profile in Profile::ALL {
                let handles = [5.0, 5.0, 5.0, 5.0, 5.0];
                let Some(curve) = file_curve(device, profile, &handles) else {
                    assert!(!profile.has_curve(), "{profile:?}");
                    continue;
                };
                assert_eq!(curve.step, device.step());
                assert_eq!(curve.points.len(), POINTS);
                assert_eq!(curve.points[0], 0.0);
                assert!(
                    curve.points.windows(2).all(|w| w[1] > w[0]),
                    "{device:?} {profile:?}"
                );
                assert!(curve.points.iter().all(|p| (0.0..=10000.0).contains(p)));
            }
        }
        let soft = file_curve(Device::Mouse, Profile::Soft, &[1.0; 5]).unwrap();
        let v = 10.0 * 0.5;
        assert!(close(
            soft.points[10],
            v * preset_gain(Device::Mouse, Profile::Soft, v).unwrap(),
            1e-4
        ));
        let flat = file_curve(Device::Touchpad, Profile::Custom, &[1.0; 5]).unwrap();
        assert!(close(flat.points[10], 1.0 * TOUCHPAD_FLAT_PX_PER_MM, 1e-3));
    }

    /// A preset's handles, then the editor's curve through them, stay
    /// close to the preset itself.
    #[test]
    fn a_preset_s_handles_give_back_its_curve() {
        for device in [Device::Mouse, Device::Touchpad] {
            for profile in Profile::PRESETS {
                let handles = preset_handles(device, profile).unwrap();
                let spline = Spline::new(device, &handles);
                for speed in device.handle_speeds() {
                    let v = speed * device.per_cm_s();
                    let preset = preset_gain(device, profile, v).unwrap();
                    assert!(
                        close(spline.gain(v), preset, 0.002),
                        "{device:?} {profile:?}"
                    );
                }
            }
        }
        assert_eq!(
            starting_handles(Device::Mouse, Profile::Standard),
            preset_handles(Device::Mouse, Profile::Soft).unwrap()
        );
    }

    /// Handles as stored: five gains within range.
    #[test]
    fn handles_are_five_gains_in_range() {
        use serde_json::json;
        assert_eq!(
            handles_of(&json!([1, 1.5, 2, 2.5, 3])),
            Some([1.0, 1.5, 2.0, 2.5, 3.0])
        );
        for bad in [
            json!([1, 1, 1, 1]),
            json!([1, 1, 1, 1, 6]),
            json!([1, 1, 1, 1, 0.05]),
            json!([1, 1, 1, 1, "2"]),
            json!({}),
            json!(null),
        ] {
            assert_eq!(handles_of(&bad), None, "{bad}");
        }
    }

    /// The graph: None is ×1 at speed 0 (×dpi/1000 for a mouse), a curve
    /// follows the speed by 2^s, Standard by libinput's own rule; the
    /// pointer's speed read back gives the hand's.
    #[test]
    fn the_graph_s_gains_and_the_hand_speed_read_back() {
        let mut model = Model::of(Device::Mouse, Profile::None);
        assert_eq!(model.gain(10.0), 1.0);
        model.dpi = 1600.0;
        assert!(close(model.gain(10.0), 1.6, 1e-9));
        model.profile = Profile::Soft;
        let soft = model.gain(10.0);
        model.speed = 1.0;
        assert!(close(model.gain(10.0), soft * 2.0, 1e-3));
        model.speed = 0.0;
        model.profile = Profile::Standard;
        model.dpi = 1000.0;
        assert!(close(model.gain(3.33), 2.0, 0.01));
        for profile in Profile::ALL {
            model.profile = profile;
            for cm_s in [1.0, 7.5, 30.0] {
                let px = model.pixels_per_second(cm_s);
                assert!(
                    close(model.hand_speed(px), cm_s, 0.01),
                    "{profile:?} {cm_s}"
                );
            }
        }
        assert_eq!(model.hand_speed(1e9), Device::Mouse.graph_max_cm_s());
        let touchpad = Model::of(Device::Touchpad, Profile::None);
        assert_eq!(touchpad.gain(4.0), 1.0);
    }

    /// The curve drawn is what Hyprland receives: the text the base writes,
    /// read back as libinput reads it, at every hand speed of the graph; a
    /// touchpad's curve waits for its measurement under Standard; an
    /// accelerated wheel makes None and Standard curves too.
    #[test]
    fn the_curve_drawn_is_the_one_hyprland_receives() {
        for (device, dpi, resolution) in [
            (Device::Mouse, 1600.0, None),
            (Device::Touchpad, 1000.0, Some(31.5)),
        ] {
            for profile in Profile::PRESETS {
                let model = Model {
                    speed: -0.35,
                    dpi,
                    resolution,
                    ..Model::of(device, profile)
                };
                let text = model.received_text().expect("a curve");
                let received = Received::parse(&text).unwrap();
                assert_eq!(received.points.len(), POINTS);
                let curve = file_curve(device, profile, &model.handles).unwrap();
                let expected = match device {
                    Device::Mouse => mouse_profile(&curve, -0.35, dpi),
                    Device::Touchpad => touchpad_profile(&curve, -0.35, 31.5),
                };
                assert_eq!(text, expected);
                for cm_s in [0.5, 2.0, 9.0, 33.0, 60.0] {
                    let v = cm_s * device.per_cm_s();
                    let (units, flat) = match device {
                        Device::Mouse => (v * dpi / 1000.0, v),
                        Device::Touchpad => (v * 31.5, v * TOUCHPAD_FLAT_PX_PER_MM),
                    };
                    assert!(close(
                        model.gain(cm_s),
                        received.output(units) / flat,
                        1e-12
                    ));
                }
            }
        }
        let unmeasured = Model::of(Device::Touchpad, Profile::Soft);
        assert_eq!(unmeasured.received_text(), None);
        assert_eq!(unmeasured.applied_profile(), Profile::Standard);
        assert_eq!(
            unmeasured.gain(5.0),
            Model::of(Device::Touchpad, Profile::Standard).gain(5.0)
        );
        let mut wheel = Model::of(Device::Mouse, Profile::Standard);
        assert_eq!(wheel.received_text(), None);
        wheel.wheel = 0.5;
        assert_eq!(wheel.received_text(), Some(standard_profile(0.0)));
        wheel.profile = Profile::None;
        assert_eq!(wheel.received_text(), Some(none_wheel_profile(0.0)));
    }

    /// libinput's reading: linear between two points, the last two carried
    /// on beyond them; a text that isn't a custom profile reads as none.
    #[test]
    fn a_received_profile_reads_as_libinput_reads_it() {
        let received = Received::parse("custom 2.0000 0.0000 1.0000 4.0000").unwrap();
        assert_eq!(received.output(0.0), 0.0);
        assert_eq!(received.output(1.0), 0.5);
        assert_eq!(received.output(3.0), 2.5);
        assert_eq!(received.output(6.0), 7.0);
        for bad in ["adaptive", "custom 1", "custom 0 0 1", "custom 1 0 x", ""] {
            assert_eq!(Received::parse(bad), None, "{bad}");
        }
    }

    /// `%.4f` as C rounds it: the exact binary value, a tie to even.
    #[test]
    fn numbers_are_written_as_lua_s_percent_4f() {
        for (value, text) in [
            (0.03125, "0.0312"),
            (0.09375, "0.0938"),
            (1.00005, "1.0001"),
            (0.0, "0.0000"),
            (10000.0, "10000.0000"),
            (2.0 / 3.0, "0.6667"),
        ] {
            assert_eq!(fmt4(value), text, "{value}");
        }
        assert_eq!(
            points_text(0.00004, &[0.0, 20000.0]),
            "0.0001 0.0000 10000.0000"
        );
    }

    /// The measurement: about 600 px across a touchpad of 40 units per mm;
    /// the median swipe gives the resolution, refused outside 10 to 200.
    #[test]
    fn a_measurement_gives_the_median_swipe_s_resolution() {
        let width = 100.0;
        let factor = measure_factor(width);
        assert!(close(factor * 40.0 * width, 600.0, 1e-9));
        assert_eq!(
            resolution_of(&[600.0, 590.0, 1200.0], factor, width),
            Some(40.0)
        );
        assert_eq!(resolution_of(&[600.0, 620.0], factor, width), Some(40.7));
        assert_eq!(resolution_of(&[], factor, width), None);
        assert_eq!(
            resolution_of(&[50.0, 50.0, 50.0], factor, width),
            None,
            "3 u/mm"
        );
        assert_eq!(resolution_of(&[9000.0; 3], factor, width), None, "600 u/mm");
    }

    #[test]
    fn the_words_are_the_contract_s() {
        let words: Vec<&str> = Profile::ALL.iter().map(|p| p.word()).collect();
        assert_eq!(
            words,
            [
                "none",
                "standard",
                "soft",
                "progressive",
                "precise",
                "custom"
            ]
        );
        for profile in Profile::ALL {
            assert_eq!(Profile::from_word(profile.word()), Some(profile));
        }
        assert_eq!(Device::from_word("touchpad"), Some(Device::Touchpad));
        assert_eq!(Device::from_word("pen"), None);
    }
}
