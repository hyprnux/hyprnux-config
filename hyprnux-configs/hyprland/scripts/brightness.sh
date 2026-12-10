#!/usr/bin/env bash
# Hyprnux brightness keys: changes the built-in panel's backlight.
#   brightness.sh <change>         a brightnessctl set value, e.g. 5%+ or 5%-
#   brightness.sh --print-device   prints the device it would change, and changes nothing
# brightnessctl alone takes the first backlight it lists, which on a hybrid-graphics laptop can be
# a GPU-level one wired to no panel (nvidia_0). The kernel parents a panel's own backlight under
# its DRM connector (.../card1/card1-eDP-1/intel_backlight), so this takes the one under a built-in
# connector (eDP, LVDS, DSI), a connected one first, as the shell's brightness slider does. With
# none, brightnessctl makes its own pick. The keys never go below 1%.
set -euo pipefail

sys=${HYPRNUX_SYSFS:-/sys}   # the tests point this at a fake tree

usage() { echo "usage: ${0##*/} <change> | --print-device"; }

device() {
    local dev link parent any=""
    for dev in "$sys"/class/backlight/*; do
        link=$(readlink -f -- "$dev") || continue
        parent=${link%/*}
        [[ ${parent##*/} =~ ^card[0-9]+-(eDP|LVDS|DSI)- ]] || continue
        if [[ $(cat -- "$parent/status" 2>/dev/null) == connected ]]; then
            echo "${dev##*/}"
            return
        fi
        any=${any:-${dev##*/}}
    done
    echo "$any"
}

case ${1:-} in
    --print-device) device; exit 0 ;;
    -h | --help) usage; exit 0 ;;
esac
if [[ $# -ne 1 || ! $1 =~ ^[0-9]+%?[+-]?$ ]]; then usage >&2; exit 2; fi

dev=$(device)
# A floor of 1% of the panel's range, so the keys dim the panel but never switch its backlight
# off. brightnessctl 0.5 reads --min-value as a raw value even with a %, so it is computed here.
min=1 max=""
limit="$sys/class/backlight/$dev/max_brightness"
if [[ -n $dev && -r $limit ]] && read -r max <"$limit" && [[ $max =~ ^[0-9]+$ ]] && ((max >= 100)); then
    min=$(((max + 99) / 100))
fi
exec brightnessctl -q ${dev:+-d "$dev"} --min-value="$min" set "$1"
