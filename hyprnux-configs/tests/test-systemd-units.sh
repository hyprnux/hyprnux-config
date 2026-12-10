#!/usr/bin/env bash
# Asks systemd itself whether starting hyprnux-session.target closes an ordering cycle. A path,
# socket or timer unit is ordered before paths.target, sockets.target or timers.target, all before
# basic.target, which graphical-session.target follows: an After=graphical-session.target on such a
# unit makes a cycle, and systemd drops the start of the unit (it stays dead). The cycle exists only
# in the transaction that starts the session target together with graphical-session.target, so that
# is what `systemd-analyze --user verify` is given, offline: a copy of systemd/ plus the vendor
# units (the trailing colon of SYSTEMD_UNIT_PATH), with an empty HOME so no unit of the user is read.
# The verdict reads the text "ordering cycle" only, never the exit status: verify also complains,
# with a failing status, about executables that this machine does not have.
# A witness copy gets the After= back on the path unit and must show the cycle; if it does not, the
# detector is blind here (an older systemd-analyze, a missing vendor unit) and the test fails
# instead of passing on silence.
#   tests/test-systemd-units.sh [WORK]    WORK: a scratch directory (default: a new mktemp -d)
# Exit 2 (SKIP) without systemd-analyze.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
PKG=$(cd "$HERE/.." && pwd)
UNITS="$PKG/systemd"
PATH_UNIT=hyprnux-window-modes.path
TARGET=hyprnux-session.target
command -v systemd-analyze >/dev/null || { echo "SKIP - systemd-analyze is not installed"; exit 2; }
if [[ $# -gt 0 ]]; then
    mkdir -p "$1"
    WORK=$(cd "$1" && pwd)
else
    WORK=$(mktemp -d)
    trap 'rm -rf "$WORK"' EXIT
fi
ANALYZE=$(command -v systemd-analyze)

# Only XDG_RUNTIME_DIR comes from the caller; without one, a private folder of the work directory.
RUNDIR=${XDG_RUNTIME_DIR:-}
if [[ -z $RUNDIR ]]; then
    RUNDIR="$WORK/run"
    mkdir -p "$RUNDIR"
    chmod 0700 "$RUNDIR"
fi
mkdir -p "$WORK/home"

for copy in real witness; do
    rm -rf "${WORK:?}/$copy"
    cp -a "$UNITS" "$WORK/$copy"
done
# The witness: the line that makes the cycle, back in [Unit] of the path unit, right after PartOf=.
awk '{ print } /^PartOf=graphical-session\.target$/ { print "After=graphical-session.target" }' \
    "$WORK/witness/$PATH_UNIT" >"$WORK/witness/$PATH_UNIT.new"
mv "$WORK/witness/$PATH_UNIT.new" "$WORK/witness/$PATH_UNIT"

passed=0 failed=0

check() {
    local name=$1; shift
    if "$@"; then passed=$((passed + 1)); echo "PASS $name"
    else failed=$((failed + 1)); echo "FAIL $name"; fi
}

# verify COPY: systemd-analyze's whole output (stdout and stderr) in WORK/COPY.out. Its status is
# ignored on purpose (see the header); a hang is cut after a minute.
verify() {
    env -i PATH=/usr/bin:/bin HOME="$WORK/home" LC_ALL=C XDG_RUNTIME_DIR="$RUNDIR" \
        SYSTEMD_UNIT_PATH="$WORK/$1:" \
        timeout 60 "$ANALYZE" --user verify --man=no "$TARGET" >"$WORK/$1.out" 2>&1 || true
}
# show COPY: what systemd-analyze printed, cut at 60 lines, for a single pass to be enough.
show() {
    echo "  systemd-analyze --user verify $TARGET ($1 copy):"
    head -n 60 "$WORK/$1.out" | sed 's/^/    /'
    [[ $(wc -l <"$WORK/$1.out") -le 60 ]] || echo "    (cut at 60 lines)"
}
has_cycle() { grep -qi 'ordering cycle' "$WORK/$1.out"; }

verify real
verify witness

# The units as shipped: no cycle in the transaction of the session target.
t_real_has_no_cycle() {
    if has_cycle real; then show real; return 1; fi
}

# The witness first: the line is really there, and systemd reports the cycle through the path unit.
t_witness_shows_cycle() {
    if ! grep -qx 'After=graphical-session.target' "$WORK/witness/$PATH_UNIT"; then
        echo "  the witness copy of $PATH_UNIT has no After=graphical-session.target"; return 1
    fi
    if ! has_cycle witness; then
        echo "  the detector is blind here: no ordering cycle with After=graphical-session.target on $PATH_UNIT"
        show witness; return 1
    fi
    if ! grep -qF "$PATH_UNIT" "$WORK/witness.out"; then
        echo "  the detector is blind here: an ordering cycle, but none that names $PATH_UNIT"
        show witness; return 1
    fi
}

check "no ordering cycle when $TARGET starts, units as shipped" t_real_has_no_cycle
check "the witness: After=graphical-session.target on $PATH_UNIT is reported as a cycle" t_witness_shows_cycle

echo "$passed passed, $failed failed"
[[ $failed -eq 0 ]]
