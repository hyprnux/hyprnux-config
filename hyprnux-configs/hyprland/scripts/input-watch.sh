#!/usr/bin/env bash
# Hyprnux input hot-plug watcher, run by hyprnux-input-watch.service: when udev adds or removes an
# input event node, asks the base to rescan the pointing devices (hyprnux.input.rescan()).
#   udev's own events, read from `udevadm monitor` (a netlink stream: no timer, no polling), and
#   --udev rather than --kernel: that event comes after udev wrote its device database.
# It only ever ends in failure, so the unit's Restart=on-failure brings it back:
#   hyprctl failed (Hyprland is gone or has no answer): stops the monitor and exits 1;
#   udevadm ended (it never does by itself): exits 1.
# The monitor is read through a process substitution, not a pipe: a pipe would keep this script
# waiting for udevadm after a failure, until the next device event.
set -euo pipefail

exec 3< <(udevadm monitor --udev --subsystem-match=input)
monitor=$!
trap 'kill "$monitor" 2>/dev/null || true' EXIT

# e.g. "UDEV  [1234.567890] add      /devices/pci0000:00/.../input/input12/event9 (input)"
event='^[A-Z]+[[:space:]]+\[[^]]*\][[:space:]]+(add|remove)[[:space:]]+/.*/event[0-9]+[[:space:]]+\(input\)$'

while IFS= read -r -u 3 line; do
    [[ $line =~ $event ]] || continue
    if ! hyprctl repl 'return hyprnux.input.rescan()' </dev/null; then
        echo "hyprnux-input-watch: hyprctl failed after: $line" >&2
        exit 1
    fi
done

status=0
wait "$monitor" || status=$?
echo "hyprnux-input-watch: udevadm monitor ended (status $status)" >&2
exit 1
