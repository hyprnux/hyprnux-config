#!/usr/bin/env bash
# Tests hyprland/scripts/brightness.sh on fake /sys trees (HYPRNUX_SYSFS) and a fake brightnessctl
# that only logs its arguments: no real backlight is ever read or written.
#   tests/test-brightness.sh [WORK]    WORK: a scratch directory (default: a new mktemp -d)
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$HERE/../hyprland/scripts/brightness.sh"
if [[ $# -gt 0 ]]; then
    mkdir -p "$1"
    WORK=$(cd "$1" && pwd)
else
    WORK=$(mktemp -d)
    trap 'rm -rf "$WORK"' EXIT
fi
BIN="$WORK/bin"
mkdir -p "$BIN"
for tool in bash cat readlink; do ln -sf "$(command -v "$tool")" "$BIN/$tool"; done
cat >"$BIN/brightnessctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$FAKE_LOG"
EOF
chmod +x "$BIN/brightnessctl"

passed=0 failed=0
C=""

# A fresh fake /sys for one case.
new_case() {
    C="$WORK/$1"
    rm -rf "$C"
    mkdir -p "$C/sys/class/backlight" "$C/sys/devices"
    : >"$C/log"
}
# backlight NAME DEVICE_DIR [STATUS] [MAX]: NAME's device directory under sys/devices, with a
# status file in DEVICE_DIR (the connector) when STATUS is given, and max_brightness MAX (552,
# this machine's panel, by default; "-" for none).
backlight() {
    local dir="$C/sys/devices/$2"
    mkdir -p "$dir/$1"
    [[ -n ${3:-} ]] && echo "$3" >"$dir/status"
    [[ ${4:-552} != - ]] && echo "${4:-552}" >"$dir/$1/max_brightness"
    ln -s "../../devices/$2/$1" "$C/sys/class/backlight/$1"
}
run() { env -i PATH="$BIN" HYPRNUX_SYSFS="$C/sys" FAKE_LOG="$C/log" bash "$SCRIPT" "$@"; }
device() { run --print-device; }

check() {
    local name=$1; shift
    if "$@"; then passed=$((passed + 1)); echo "PASS $name"
    else failed=$((failed + 1)); echo "FAIL $name"; fi
}

# This machine's shape: the NVIDIA driver's GPU-level backlight listed first, the panel's own
# under card1-eDP-1.
t_hybrid() {
    new_case hybrid
    backlight nvidia_0 pci0000:00/0000:00:01.0/0000:01:00.0
    backlight intel_backlight pci0000:00/0000:00:02.0/drm/card1/card1-eDP-1 connected
    [[ $(device) == intel_backlight ]] || return 1
    run 5%+ && [[ $(cat "$C/log") == "-q -d intel_backlight --min-value=6 set 5%+" ]]
}
t_connected_first() {
    new_case connected
    backlight panel_a pci0000:00/drm/card0/card0-eDP-1 disconnected
    backlight panel_b pci0000:00/drm/card0/card0-eDP-2 connected
    [[ $(device) == panel_b ]]
}
t_built_in_without_status() {
    new_case nostatus
    backlight acpi_video0 LNXSYSTM:00/LNXVIDEO:00
    backlight lvds_bl pci0000:00/drm/card0/card0-LVDS-1
    [[ $(device) == lvds_bl ]]
}
t_dsi() {
    new_case dsi
    backlight dsi_bl platform/soc/drm/card0/card0-DSI-1 connected
    [[ $(device) == dsi_bl ]]
}
# A backlight under an external connector is not the panel's.
t_external_only() {
    new_case external
    backlight ddcci_bl pci0000:00/drm/card0/card0-DP-1 connected
    backlight acpi_video0 LNXSYSTM:00/LNXVIDEO:00
    [[ $(device) == "" ]] || return 1
    run 5%- && [[ $(cat "$C/log") == "-q --min-value=1 set 5%-" ]]
}
t_no_backlight() {
    new_case none
    [[ $(device) == "" ]] || return 1
    run 10% && [[ $(cat "$C/log") == "-q --min-value=1 set 10%" ]]
}
t_bad_argument() {
    new_case bad
    backlight intel_backlight pci0000:00/drm/card1/card1-eDP-1 connected
    local arg
    for arg in "" "5%+ -d x" "-5" "5%+;reboot" "max"; do
        ! run "$arg" 2>/dev/null || return 1
    done
    ! run 5%+ 5%- 2>/dev/null || return 1
    [[ ! -s $C/log ]]
}
# The floor is 1% of the device's range, rounded up; never below brightnessctl's own 1.
t_floor() {
    local max want
    for max in "552 6" "100 1" "7 1" "120000 1200" "96000 960" "- 1" "junk 1"; do
        want=${max#* } max=${max% *}
        new_case "floor-$max"
        backlight intel_backlight pci0000:00/drm/card1/card1-eDP-1 connected "$max"
        run 5%- && [[ $(cat "$C/log") == "-q -d intel_backlight --min-value=$want set 5%-" ]] \
            || { echo "  max $max: $(cat "$C/log")"; return 1; }
    done
}
t_catalog() {
    grep -qF 'args = base("/scripts/brightness.sh 5%+")' "$HERE/../hyprland/defaults/binds/catalog.lua" \
        && grep -qF 'args = base("/scripts/brightness.sh 5%-")' "$HERE/../hyprland/defaults/binds/catalog.lua" \
        && ! grep -q 'brightnessctl' "$HERE/../hyprland/defaults/binds/catalog.lua"
}

check "hybrid graphics: the panel's backlight, not the GPU's listed first" t_hybrid
check "two built-in connectors: the connected one" t_connected_first
check "a built-in connector without a status file still counts" t_built_in_without_status
check "DSI panels count as built-in" t_dsi
check "only external or ACPI backlights: brightnessctl's own pick" t_external_only
check "no backlight at all: brightnessctl's own pick" t_no_backlight
check "anything but one brightnessctl value is refused before brightnessctl runs" t_bad_argument
check "the keys never go below 1% of the panel's range" t_floor
check "the brightness keys run this script" t_catalog

echo "$passed passed, $failed failed"
[[ $failed -eq 0 ]]
