#!/usr/bin/env bash
# Tests hyprland/scripts/input-watch.sh against a fake udevadm (prints canned events, then ends or
# stays alive) and a fake hyprctl (logs its arguments, fails on a chosen call). The script runs with
# PATH = WORK/bin only, so the real udevadm and hyprctl can never be reached.
#   tests/test-input-watch.sh [WORK]    WORK: a scratch directory (default: a new mktemp -d)
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
PKG=$(cd "$HERE/.." && pwd)
# shellcheck source=layout.sh
source "$HERE/layout.sh"
SCRIPT="$PKG/hyprland/scripts/input-watch.sh"
UNIT="$PKG/systemd/hyprnux-input-watch.service"
if [[ $# -gt 0 ]]; then
    mkdir -p "$1"
    WORK=$(cd "$1" && pwd)
else
    WORK=$(mktemp -d)
    trap 'rm -rf "$WORK"' EXIT
fi
BIN="$WORK/bin"
mkdir -p "$BIN"
for tool in bash env timeout sleep wc; do ln -sf "$(command -v "$tool")" "$BIN/$tool"; done

# udevadm: logs its arguments, writes its pid, prints FAKE_EVENTS, then exits 0, or (FAKE_ALIVE)
# stays alive like the real monitor does.
cat >"$BIN/udevadm" <<'EOF2'
#!/usr/bin/env bash
printf '%s\n' "$*" >"$FAKE_DIR/udevadm.args"
echo $$ >"$FAKE_DIR/udevadm.pid"
while IFS= read -r line; do printf '%s\n' "$line"; done <"$FAKE_DIR/events"
[[ -n ${FAKE_ALIVE:-} ]] && exec sleep 30
exit 0
EOF2
# hyprctl: logs its arguments; fails on its FAKE_FAIL_AT-th call.
cat >"$BIN/hyprctl" <<'EOF2'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$FAKE_DIR/hyprctl.log"
n=$(wc -l <"$FAKE_DIR/hyprctl.log" 2>/dev/null || echo 0)
[[ ${FAKE_FAIL_AT:-0} -ne 0 && $n -eq $FAKE_FAIL_AT ]] && exit 4
exit 0
EOF2
chmod +x "$BIN/udevadm" "$BIN/hyprctl"

passed=0 failed=0
C=""
RC=0

# new_case NAME: a fresh case directory; events come from stdin.
new_case() {
    C="$WORK/$1"
    rm -rf "$C"
    mkdir -p "$C"
    : >"$C/hyprctl.log"
    cat >"$C/events"
}
# run: the script, in a clean environment, under a timeout (a hang is a failure, status 124).
run() {
    RC=0
    env -i PATH="$BIN" FAKE_DIR="$C" ${FAKE_ALIVE:+FAKE_ALIVE=1} FAKE_FAIL_AT="${FAKE_FAIL_AT:-0}" \
        timeout 10 bash "$SCRIPT" >"$C/out" 2>"$C/err" || RC=$?
}
calls() { wc -l <"$C/hyprctl.log" | tr -d ' '; }

check() {
    local name=$1; shift
    if "$@"; then passed=$((passed + 1)); echo "PASS $name"
    else failed=$((failed + 1)); echo "FAIL $name"; fi
}

RESCAN='repl return hyprnux.input.rescan()'

# Only the add and remove of an event node count: not change, bind, unbind, the input device
# itself, a mouse node, another subsystem, nor the monitor's own header.
t_filter() {
    new_case filter <<'EOF2'
monitor will print the received events for:
UDEV - the event which udev sends out after rule processing

UDEV  [100.000001] add      /devices/pci0000:00/usb1/1-2/1-2:1.0/input/input12 (input)
UDEV  [100.000002] add      /devices/pci0000:00/usb1/1-2/1-2:1.0/input/input12/mouse3 (input)
UDEV  [100.000003] add      /devices/pci0000:00/usb1/1-2/1-2:1.0/input/input12/event9 (input)
UDEV  [100.000004] change   /devices/pci0000:00/usb1/1-2/1-2:1.0/input/input12/event9 (input)
UDEV  [100.000005] bind     /devices/pci0000:00/usb1/1-2/1-2:1.0 (usb)
UDEV  [100.000006] add      /devices/pci0000:00/usb1/1-2/1-2:1.0/hidraw/hidraw4 (hidraw)
UDEV  [100.000007] unbind   /devices/pci0000:00/usb1/1-2/1-2:1.0/input/input12/event9 (input)
UDEV  [100.000008] remove   /devices/pci0000:00/usb1/1-2/1-2:1.0/input/input12/event9 (input)
UDEV  [100.000009] remove   /devices/pci0000:00/usb1/1-2/1-2:1.0/input/input12/js0 (input)
UDEV  [100.000010] add      /devices/virtual/input/input13/event10x (input)
UDEV  [100.000011] add      /devices/virtual/input/input13/event10 (input) trailing
EOF2
    run
    [[ $(calls) == 2 ]] || return 1
    [[ $(sort -u "$C/hyprctl.log") == "$RESCAN" ]]
}

# One rescan per matching line, identical lines included: no coalescing, no delay.
t_one_per_line() {
    new_case one-per-line <<'EOF2'
UDEV  [1.000001] add      /devices/a/event3 (input)
UDEV  [1.000002] add      /devices/a/event3 (input)
UDEV  [1.000003] remove   /devices/a/event3 (input)
UDEV  [1.000004] add      /devices/b/event14 (input)
EOF2
    run
    [[ $(calls) == 4 ]]
}

# The monitor is asked for udev's events (not the kernel's) of the input subsystem only.
t_udevadm_args() {
    new_case udevadm-args </dev/null
    run
    [[ $(cat "$C/udevadm.args") == "monitor --udev --subsystem-match=input" ]]
}

# hyprctl failing ends the loop with a failure (Restart=on-failure), at that line: the next lines
# are not read, and the monitor, still alive, is stopped: the script does not wait for it.
t_hyprctl_fails() {
    new_case hyprctl-fails <<'EOF2'
UDEV  [1.000001] add      /devices/a/event3 (input)
UDEV  [1.000002] add      /devices/a/event4 (input)
UDEV  [1.000003] add      /devices/a/event5 (input)
UDEV  [1.000004] add      /devices/a/event6 (input)
EOF2
    FAKE_ALIVE=1 FAKE_FAIL_AT=2 run
    [[ $RC -eq 1 ]] || return 1
    [[ $(calls) == 2 ]] || return 1
    grep -q 'hyprctl failed after: .*event4 (input)' "$C/err" || return 1
    local pid
    pid=$(cat "$C/udevadm.pid")
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        kill -0 "$pid" 2>/dev/null || return 0
        timeout 1 sleep 0.2 || true
    done
    echo "  udevadm $pid still alive" >&2
    return 1
}

# The monitor ending is a failure too, even when every rescan went well: a watcher that no longer
# watches has to be restarted.
t_udevadm_ends() {
    new_case udevadm-ends <<'EOF2'
UDEV  [1.000001] add      /devices/a/event3 (input)
EOF2
    run
    [[ $RC -eq 1 ]] || return 1
    [[ $(calls) == 1 ]] || return 1
    grep -q 'udevadm monitor ended (status 0)' "$C/err"
}

# A waiting monitor means a waiting script: no event, no call, no exit within the time we give it.
t_idle_waits() {
    new_case idle </dev/null
    RC=0
    env -i PATH="$BIN" FAKE_DIR="$C" FAKE_ALIVE=1 timeout 3 bash "$SCRIPT" >/dev/null 2>&1 || RC=$?
    [[ $RC -eq 124 && $(calls) == 0 ]]
}

# The wiring: the unit runs the script's installed path, the session target wants the unit, and nothing polls.
t_wiring() {
    [[ -x $SCRIPT ]] || return 1
    local installed=/usr/share/hyprnux/hyprland/scripts/input-watch.sh
    grep -qx "ExecStart=/usr/bin/bash $installed" "$UNIT" || return 1
    # The unit's PATH governs the tools: /usr/bin only, and the script calls them by bare name.
    grep -qx 'Environment=PATH=/usr/bin' "$UNIT" || return 1
    [[ $(grep -c '^Environment=' "$UNIT") == 1 ]] || return 1
    grep -qF 'exec 3< <(udevadm monitor ' "$SCRIPT" || return 1
    grep -qF 'if ! hyprctl repl ' "$SCRIPT" || return 1
    ! grep -qE '/(udevadm|hyprctl)' "$SCRIPT" || return 1
    [[ $(readlink "$PKG/systemd/hyprnux-session.target.wants/hyprnux-input-watch.service") == ../hyprnux-input-watch.service ]] || return 1
    ! grep -qE '\bsleep\b|\btimeout\b|OnCalendar|OnUnitActiveSec' "$SCRIPT" "$UNIT"
}

# The scripts glob lives in the recipe of hyprnux-hyprland (checked only where that recipe is): $1 is its path.
t_install_glob() {
    grep -q 'hyprland/scripts/\*\.sh' "$1"
}

check "only add/remove of an event node triggers a rescan" t_filter
check "one rescan per matching line" t_one_per_line
check "udevadm monitor --udev, input subsystem" t_udevadm_args
check "hyprctl failing exits 1 at once and stops the monitor" t_hyprctl_fails
check "the monitor ending exits 1" t_udevadm_ends
check "an idle monitor means a waiting script, no call" t_idle_waits
check "unit, wants link, no polling" t_wiring
# The recipe is next to this package or in the recipes folder of the checkout around it; when it is in neither,
# layout_recipe says so on stderr and this one check is left out, without a failure.
if recipe=$(layout_recipe hyprnux-hyprland); then
    check "the recipe's scripts glob installs it" t_install_glob "$recipe"
fi

echo "$passed passed, $failed failed"
[[ $failed -eq 0 ]]
