.pragma library

/**
 * Which /sys/class/backlight device drives the internal panel.
 * brightnessctl's default is simply the first device it lists, and on a
 * hybrid-graphics laptop that can be a GPU-level backlight wired to no
 * panel (`nvidia_0`, registered by the NVIDIA driver), so writes went
 * nowhere while the real one (`intel_backlight`) stayed put. The kernel
 * parents a panel's own backlight under its DRM connector
 * (`.../card1/card1-eDP-1/intel_backlight`), which is what this picks.
 * Pure: services/Brightness.qml feeds it
 * `find /sys/class/backlight/ -mindepth 1 -maxdepth 1 -printf '%f %l\n'`
 * and the live output names. Unit-tested in tests/tst_backlight_pick.qml.
 */

/** Connector-name prefixes of built-in panels. */
var INTERNAL_PREFIXES = ["eDP-", "LVDS-", "DSI-"];

/**
 * Parse `find -printf '%f %l\n'` output into `[{ name, connector }]`, in
 * listing order. `connector` is the DRM connector the device sits under,
 * without its `cardN-` prefix ("eDP-1"), or "" for a device parented
 * elsewhere (a GPU-level or ACPI backlight).
 */
function parseList(text) {
    let out = [];
    let lines = (typeof text === "string" ? text : "").split("\n");
    for (let i = 0; i < lines.length; i++) {
        let line = lines[i].trim();
        if (line === "") continue;
        let space = line.indexOf(" ");
        let name = space < 0 ? line : line.slice(0, space);
        let link = space < 0 ? "" : line.slice(space + 1);
        if (!/^[A-Za-z0-9_.:-]+$/.test(name)) continue;
        let connector = "";
        let parts = link.split("/");
        for (let j = 0; j < parts.length; j++) {
            let m = /^card\d+-(.+)$/.exec(parts[j]);
            if (m) connector = m[1];
        }
        out.push({ name: name, connector: connector });
    }
    return out;
}

function _isInternal(connector) {
    for (let i = 0; i < INTERNAL_PREFIXES.length; i++)
        if (connector.indexOf(INTERNAL_PREFIXES[i]) === 0) return true;
    return false;
}

/**
 * The device to drive, or "" to let brightnessctl pick (no device listed).
 * In order: the backlight under a built-in connector that is a live
 * output; then one under any built-in connector; then the first listed
 * (brightnessctl's own default).
 *
 * @param {Array<{name: string, connector: string}>} devices - parseList's result
 * @param {Array<string>} outputs - live Hyprland output names
 */
function pick(devices, outputs) {
    let list = Array.isArray(devices) ? devices : [];
    let live = Array.isArray(outputs) ? outputs : [];
    for (let i = 0; i < list.length; i++)
        if (_isInternal(list[i].connector) && live.indexOf(list[i].connector) >= 0) return list[i].name;
    for (let i = 0; i < list.length; i++)
        if (_isInternal(list[i].connector)) return list[i].name;
    return list.length > 0 ? list[0].name : "";
}
