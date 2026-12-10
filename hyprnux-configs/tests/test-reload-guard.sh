#!/usr/bin/env bash
# Tests libalpm/hyprnux-hyprland-reload-guard against fake hyprctl, setpriv, stat and
# systemd-detect-virt on a fake /run/user tree (HYPRNUX_RUN_DIR), then checks the two hooks'
# alpm-hooks(5) fields and what PKGBUILD installs. The script runs with PATH = WORK/bin only, so the
# real hyprctl can never be reached; the sessions' Hyprland processes are sleeps named Hyprland.
# The root cases run in a user namespace (unshare -r) and SKIP without one.
#   tests/test-reload-guard.sh [WORK]    WORK: a scratch directory (default: a new mktemp -d)
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
PKG=$(cd "$HERE/.." && pwd)
# shellcheck source=layout.sh
source "$HERE/layout.sh"
SCRIPT="$PKG/libalpm/hyprnux-hyprland-reload-guard"
HOOKS="$PKG/libalpm/hooks"
PAUSE_HOOK=10-hyprnux-hyprland-reload-guard-pause.hook
RESUME_HOOK=90-hyprnux-hyprland-reload-guard-resume.hook
FAKE_PIDS=()
if [[ $# -gt 0 ]]; then
    mkdir -p "$1"
    WORK=$(cd "$1" && pwd)
    trap 'kill "${FAKE_PIDS[@]}" 2>/dev/null || true' EXIT
else
    WORK=$(mktemp -d)
    trap 'kill "${FAKE_PIDS[@]}" 2>/dev/null || true; rm -rf "$WORK"' EXIT
fi
BIN="$WORK/bin"
mkdir -p "$BIN"
for tool in bash env id timeout head tr sleep; do
    ln -sf "$(command -v "$tool")" "$BIN/$tool"
done
REAL_STAT=$(command -v stat)

# Every fake appends one line per call to WORK/calls.log. hyprctl answers by instance signature:
#   ccc_*: no connection (exit 4)   ddd_*: a hyprlang session   eee_*: eval raises an error (exit 7)
#   fff_*: no answer in time (exit 6)   zzz_*: hangs   stp_*: stops itself   esc_*: control bytes
#   anything else: ok
cat >"$BIN/hyprctl" <<'EOF'
#!/usr/bin/env bash
work=${0%/bin/*}
leak=""
[[ -n ${TEST_CANARY:-} || -n ${HYPRLAND_INSTANCE_SIGNATURE:-} ]] && leak=" LEAKED-ENV"
{ printf 'hyprctl uid=%s runtime=%s' "$(id -u)" "${XDG_RUNTIME_DIR#"$work"/}"; printf ' [%s]' "$@"; echo "$leak"; } >>"$work/calls.log"
[[ $1 == --instance ]] || { echo "no --instance"; exit 1; }
case $2:$3 in
    ccc_*) echo "Couldn't connect to $XDG_RUNTIME_DIR/hypr/$2/.socket.sock. (4)"; exit 4 ;;
    fff_*) printf "Hyprland IPC didn't respond in time\n\nCouldn't read (6)\n"; exit 6 ;;
    zzz_*) sleep 60; echo ok; exit 0 ;;
    stp_*) kill -STOP $$; echo ok; exit 0 ;;
    esc_*) printf 'x\e]0;TITLE\a\r\e[2Kerror: spoofed \xc3\xa9\n'; exit 3 ;;
    ddd_*:eval) echo "eval is only supported with the lua config manager"; exit 0 ;;
    eee_*:eval) echo 'error: [string "hl.config(...)"]:1: boom'; exit 7 ;;
esac
echo ok
EOF
# setpriv: logs its options, then runs the command after -- (without switching users).
cat >"$BIN/setpriv" <<'EOF'
#!/usr/bin/env bash
work=${0%/bin/*}
opts=()
while [[ $# -gt 0 && $1 != -- ]]; do opts+=("$1"); shift; done
shift
{ printf 'setpriv'; printf ' [%s]' "${opts[@]}"; echo; } >>"$work/calls.log"
exec "$@"
EOF
# stat -c FORMAT -- PATH: the owner WORK/owners lists for PATH ("path uid gid") in FORMAT's %u and
# %g, else the real one.
cat >"$BIN/stat" <<EOF
#!/usr/bin/env bash
work=\${0%/bin/*}
path=\${!#}
if [[ \$1 == -c && -f \$work/owners ]]; then
    while read -r p u g; do
        if [[ \$p == "\$path" ]]; then out=\${2//%u/\$u}; echo "\${out//%g/\$g}"; exit 0; fi
    done <"\$work/owners"
fi
exec "$REAL_STAT" "\$@"
EOF
# systemd-detect-virt --quiet --chroot: in a chroot when WORK/chroot exists.
cat >"$BIN/systemd-detect-virt" <<'EOF'
#!/usr/bin/env bash
work=${0%/bin/*}
[[ -e $work/chroot ]]
EOF
chmod 755 "$BIN"/hyprctl "$BIN"/setpriv "$BIN"/stat "$BIN"/systemd-detect-virt

# A running Hyprland, as the guard checks one: a process whose comm is Hyprland. WORK/owners gives
# the ones of other users their owner.
mkdir -p "$WORK/fake"
ln -sf "$(command -v sleep)" "$WORK/fake/Hyprland"
fake_hyprland() { "$WORK/fake/Hyprland" 3600 & FAKE_PIDS+=("$!"); }
fake_hyprland; HYPR=$!            # this user's
fake_hyprland; HYPR_4242=$!       # uid 4242's
fake_hyprland; HYPR_4343=$!       # uid 4343's

PAUSE_LUA='hl.config({ misc = { disable_autoreload = true } }); hl.exec_scheduled_prop_refresh_immediately()'
RESUME_LUA='hl.config({ misc = { disable_autoreload = false } }); hl.exec_scheduled_prop_refresh_immediately()'
ME=$(id -u)
NOT_HYPRLAND=$$   # this test's own pid: alive, but not a Hyprland
DEAD=99999999     # above any pid_max (at most 2^22): never a running process

passed=0
failed=0
TREE=""
RC=0

# A tree of runtime directories: TREE/<runtime>/hypr/<signature>/{hyprland.lock,.socket.sock}
new_tree() {
    TREE="$WORK/$1"
    rm -rf "$TREE"
    mkdir -p "$TREE"
    {
        echo "/proc/$HYPR_4242 4242 4242"
        echo "/proc/$HYPR_4343 4343 4344"
    } >"$WORK/owners"
}
instance() {   # runtime signature lock-pid|- socket|-
    local d="$TREE/$1/hypr/$2"
    mkdir -p "$d"
    [[ $3 == - ]] || printf '%s\nwayland-1\n' "$3" >"$d/hyprland.lock"
    [[ $4 == - ]] || : >"$d/.socket.sock"
}
owner() { echo "$TREE/$1 $2 $3" >>"$WORK/owners"; }   # runtime uid gid

# Runs the guard (stdout discarded, stderr kept), with nothing inherited but what is listed here
# (LIMITS: its HYPRNUX_GUARD_LIMITS, when set). Under `as_root`, it runs in a user namespace where
# this user is root. ELAPSED: how long it took, in seconds.
run_guard() {   # [as_root] mode
    local prefix=() limits=() start=$SECONDS
    if [[ ${1:-} == as_root ]]; then
        prefix=(unshare -r)
        shift
    fi
    [[ -z ${LIMITS:-} ]] || limits=(HYPRNUX_GUARD_LIMITS="$LIMITS")
    : >"$WORK/calls.log"
    RC=0
    "${prefix[@]}" env -i PATH="$BIN" LC_ALL=C TEST_CANARY=1 HYPRNUX_RUN_DIR="$TREE" "${limits[@]}" "$SCRIPT" "$@" \
        2>"$WORK/stderr" >/dev/null || RC=$?
    ELAPSED=$((SECONDS - start))
}

call() {   # uid runtime signature hyprctl-args...: one expected hyprctl line
    local uid=$1 runtime=$2 sig=$3
    shift 3
    printf 'hyprctl uid=%s runtime=%s [--instance] [%s]' "$uid" "${TREE#"$WORK"/}/$runtime" "$sig"
    printf ' [%s]' "$@"
    echo
}
setpriv_call() { echo "setpriv [--reuid=$1] [--regid=$2] [--clear-groups]"; }

expect() {
    local what=$1
    shift
    if ! "$@"; then
        echo "  expected: $what"
        echo "  calls:"
        sed 's/^/    /' "$WORK/calls.log"
        echo "  stderr:"
        sed 's/^/    /' "$WORK/stderr"
        exit 1
    fi
}
calls_are() {   # the whole call log, in order
    if ! diff -u --label expected --label calls "$1" "$WORK/calls.log" >"$WORK/diff"; then
        sed 's/^/    /' "$WORK/diff"
        return 1
    fi
}
said() { grep -qF -- "$1" "$WORK/stderr"; }

check() {   # each case runs in a subshell; its first unmet expectation exits it
    local name=$1
    shift
    if ("$@"); then
        passed=$((passed + 1))
        echo "PASS $name"
    else
        failed=$((failed + 1))
        echo "FAIL $name"
    fi
}

# One tree for the unprivileged cases: sessions of this user in every state, and one of another user.
user_tree() {
    new_tree user-run
    instance "$ME" aaa_1_1 "$HYPR" sock
    instance "$ME" bbb_2_2 "$DEAD" sock        # crashed: its lock names a dead pid
    instance "$ME" ccc_3_3 "$HYPR" sock        # a stale socket
    instance "$ME" ddd_4_4 "$HYPR" sock        # hyprlang session
    instance "$ME" eee_5_5 "$HYPR" sock        # eval fails
    instance "$ME" fff_6_6 "$HYPR" sock        # hung
    instance "$ME" ggg_7_7 "$HYPR" -           # no socket
    instance "$ME" hhh_8_8 - sock              # no lock
    instance "$ME" iii_0_0 "$NOT_HYPRLAND" sock   # crashed, its pid reused by another program
    instance "$ME" jjj_0_0 "$HYPR_4242" sock   # its lock names another user's Hyprland
    instance "$ME" notaninstance "$HYPR" sock  # not a signature
    instance 4242 iii_9_9 "$HYPR_4242" sock
    owner 4242 4242 4242
}

t_usage() {
    new_tree usage
    run_guard
    expect "no argument: exit 2" test "$RC" -eq 2
    expect "usage on stderr" said "usage: hyprnux-hyprland-reload-guard pause|resume"
    run_guard bogus
    expect "unknown mode: exit 2" test "$RC" -eq 2
    expect "nothing run" test ! -s "$WORK/calls.log"
}

t_pause() {
    user_tree
    run_guard pause
    expect "exit 0" test "$RC" -eq 0
    {
        call "$ME" "$ME" aaa_1_1 eval "$PAUSE_LUA"
        call "$ME" "$ME" ccc_3_3 eval "$PAUSE_LUA"
        call "$ME" "$ME" ddd_4_4 eval "$PAUSE_LUA"
        call "$ME" "$ME" eee_5_5 eval "$PAUSE_LUA"
        call "$ME" "$ME" fff_6_6 eval "$PAUSE_LUA"
    } >"$WORK/expected"
    expect "one eval per running session, in its own runtime dir, nothing inherited" calls_are "$WORK/expected"
    expect "paused" said "uid $ME, aaa_1_1: autoreload paused"
    expect "stale socket" said "uid $ME, ccc_3_3: not paused (exit 4: Couldn't connect to"
    expect "hyprlang" said "uid $ME, ddd_4_4: hyprlang config, nothing to pause"
    expect "eval error" said "uid $ME, eee_5_5: not paused (exit 7: error: "
    expect "hung" said "uid $ME, fff_6_6: not paused (exit 6: Hyprland IPC didn't respond in time)"
    expect "another user needs root" said "uid 4242, iii_9_9: another user's session needs root, skipped"
    expect "a crashed session is silent" bash -c '! grep -qE "bbb_2_2|iii_0_0|jjj_0_0" "$0"' "$WORK/stderr"
}

t_resume() {
    user_tree
    run_guard resume
    expect "exit 0" test "$RC" -eq 0
    {
        call "$ME" "$ME" aaa_1_1 eval "$RESUME_LUA"
        call "$ME" "$ME" aaa_1_1 reload
        call "$ME" "$ME" ccc_3_3 eval "$RESUME_LUA"
        call "$ME" "$ME" ddd_4_4 eval "$RESUME_LUA"
        call "$ME" "$ME" eee_5_5 eval "$RESUME_LUA"
        call "$ME" "$ME" eee_5_5 reload
        call "$ME" "$ME" fff_6_6 eval "$RESUME_LUA"
    } >"$WORK/expected"
    expect "autoreload back on, then exactly one reload per reachable Lua session" calls_are "$WORK/expected"
    expect "reloaded" said "uid $ME, aaa_1_1: reloaded"
    expect "unreachable: no reload" said "uid $ME, ccc_3_3: unreachable, skipped (Couldn't connect to"
    expect "hyprlang: no reload" said "uid $ME, ddd_4_4: hyprlang config, not reloaded"
    expect "eval error: reload anyway" said "uid $ME, eee_5_5: autoreload not re-enabled (exit 7: error: "
    expect "eval error: reloaded" said "uid $ME, eee_5_5: reloaded"
    expect "hung: no reload" said "uid $ME, fff_6_6: unreachable, skipped (Hyprland IPC didn't respond in time)"
}

t_nothing_running() {
    new_tree empty
    run_guard pause
    expect "pause, no runtime dirs: exit 0" test "$RC" -eq 0
    TREE="$WORK/does-not-exist"
    run_guard resume
    expect "resume, no run dir: exit 0" test "$RC" -eq 0
    expect "nothing run" test ! -s "$WORK/calls.log"
    expect "nothing said" test ! -s "$WORK/stderr"
}

t_no_hyprctl() {
    user_tree
    local saved="$WORK/hyprctl.saved"
    mv "$BIN/hyprctl" "$saved"
    run_guard resume
    mv "$saved" "$BIN/hyprctl"
    expect "exit 0" test "$RC" -eq 0
    expect "said so" said "hyprctl not found, nothing to resume"
}

t_as_root() {
    new_tree root-run
    instance 0 jjj_10_10 "$HYPR" sock        # root's own session: no setpriv
    instance 4242 kkk_11_11 "$HYPR_4242" sock
    instance 4343 lll_12_12 "$HYPR_4343" sock
    instance 4343 ccc_13_13 "$HYPR_4343" sock   # unreachable: no reload
    owner 4242 4242 4242
    owner 4343 4343 4344
    run_guard as_root pause
    expect "pause: exit 0" test "$RC" -eq 0
    {
        call 0 0 jjj_10_10 eval "$PAUSE_LUA"
        setpriv_call 4242 4242   # the lock, read as its owner
        setpriv_call 4242 4242
        call 0 4242 kkk_11_11 eval "$PAUSE_LUA"
        setpriv_call 4343 4344
        setpriv_call 4343 4344
        call 0 4343 ccc_13_13 eval "$PAUSE_LUA"
        setpriv_call 4343 4344
        setpriv_call 4343 4344
        call 0 4343 lll_12_12 eval "$PAUSE_LUA"
    } >"$WORK/expected"
    expect "pause: each session as its owner (uid and gid), its lock read as its owner too" calls_are "$WORK/expected"
    run_guard as_root resume
    expect "resume: exit 0" test "$RC" -eq 0
    {
        call 0 0 jjj_10_10 eval "$RESUME_LUA"
        call 0 0 jjj_10_10 reload
        setpriv_call 4242 4242
        setpriv_call 4242 4242
        call 0 4242 kkk_11_11 eval "$RESUME_LUA"
        setpriv_call 4242 4242
        call 0 4242 kkk_11_11 reload
        setpriv_call 4343 4344
        setpriv_call 4343 4344
        call 0 4343 ccc_13_13 eval "$RESUME_LUA"
        setpriv_call 4343 4344
        setpriv_call 4343 4344
        call 0 4343 lll_12_12 eval "$RESUME_LUA"
        setpriv_call 4343 4344
        call 0 4343 lll_12_12 reload
    } >"$WORK/expected"
    expect "resume: each session as its owner, one reload each" calls_are "$WORK/expected"
}

# What a user can put in their own runtime directory costs a transaction a bounded time: a lock that
# blocks or never ends, a socket that never answers, a hyprctl stopped by its user, a reply with
# control bytes for the admin's terminal.
t_hostile() {
    new_tree hostile
    instance "$ME" aaa_1_1 "$HYPR" sock
    local d="$TREE/$ME/hypr"
    mkdir -p "$d/fifo_2_2" "$d/zero_3_3"
    mkfifo "$d/fifo_2_2/hyprland.lock"               # a lock no one ever writes
    ln -s /dev/zero "$d/zero_3_3/hyprland.lock"      # a lock that never ends
    : >"$d/fifo_2_2/.socket.sock"
    : >"$d/zero_3_3/.socket.sock"
    instance "$ME" zzz_4_4 "$HYPR" sock
    instance "$ME" stp_5_5 "$HYPR" sock
    instance "$ME" esc_6_6 "$HYPR" sock
    LIMITS="1 1 60" run_guard pause
    expect "exit 0" test "$RC" -eq 0
    {
        call "$ME" "$ME" aaa_1_1 eval "$PAUSE_LUA"
        call "$ME" "$ME" esc_6_6 eval "$PAUSE_LUA"
        call "$ME" "$ME" stp_5_5 eval "$PAUSE_LUA"
        call "$ME" "$ME" zzz_4_4 eval "$PAUSE_LUA"
    } >"$WORK/expected"
    expect "a lock that blocks or never ends: no session" calls_are "$WORK/expected"
    expect "paused" said "uid $ME, aaa_1_1: autoreload paused"
    expect "hung: killed at the limit" said "uid $ME, zzz_4_4: not paused (no answer within 1 s)"
    expect "stopped: killed at the limit" said "uid $ME, stp_5_5: not paused (no answer within 1 s)"
    expect "control bytes shown as ?" said "uid $ME, esc_6_6: not paused (exit 3: x?]0;TITLE???[2Kerror: spoofed ??)"
    expect "nothing but printable ASCII on stderr" bash -c '! LC_ALL=C grep -q "[^[:print:]]" "$0"' "$WORK/stderr"
    expect "bounded: 2 lock reads and 2 calls of 1 s, 2 s to spare (took ${ELAPSED}s)" test "$ELAPSED" -le 6
}

# All of one user's sessions share one time limit, then the rest are skipped, said once.
t_user_limit() {
    new_tree user-limit
    local i
    for i in 1 2 3 4 5; do instance "$ME" "zzz_${i}_$i" "$HYPR" sock; done
    LIMITS="1 1 2" run_guard resume
    expect "exit 0" test "$RC" -eq 0
    local n
    n=$(grep -c '^hyprctl' "$WORK/calls.log" || true)
    expect "at most 3 of the 5 hung sessions tried (got $n)" test "$n" -le 3
    expect "no reload after a timed-out eval" bash -c '! grep -q "\[reload\]" "$0"' "$WORK/calls.log"
    expect "timed out: skipped" said "uid $ME, zzz_1_1: no answer within 1 s, skipped"
    expect "the rest skipped, said once" test "$(grep -c "uid $ME: its sessions took 2 s, the others are skipped" "$WORK/stderr")" -eq 1
    expect "bounded (took ${ELAPSED}s)" test "$ELAPSED" -le 6
}

t_chroot() {
    user_tree
    : >"$WORK/chroot"
    run_guard pause
    rm -f "$WORK/chroot"
    expect "exit 0" test "$RC" -eq 0
    expect "said so" said "running in a chroot, nothing to pause"
    expect "no session reached" test ! -s "$WORK/calls.log"
}

# The fields of an alpm hook, one "section key value" line each ("section name" opens one); what
# alpm's ini parser would refuse, or alpm-hooks(5) does not define, becomes an "error" line.
hook_fields() {
    local section="" line n=0
    while IFS= read -r line || [[ -n $line ]]; do
        n=$((n + 1))
        line=${line%%#*}
        line=${line#"${line%%[![:space:]]*}"}
        line=${line%"${line##*[![:space:]]}"}
        [[ -z $line ]] && continue
        if [[ $line =~ ^\[(Trigger|Action)\]$ ]]; then
            section=${BASH_REMATCH[1]}
            echo "section $section"
        elif [[ -z $section ]]; then
            echo "error line $n: outside a section"
        elif [[ $section == Trigger && $line =~ ^(Operation|Type|Target)[[:space:]]*=[[:space:]]*(.+)$ ]] ||
            [[ $section == Action && $line =~ ^(Description|When|Exec|Depends)[[:space:]]*=[[:space:]]*(.+)$ ]]; then
            echo "$section ${BASH_REMATCH[1]} ${BASH_REMATCH[2]}"
        elif [[ $section == Action && $line =~ ^(AbortOnFail|NeedsTargets)$ ]]; then
            echo "$section $line"
        else
            echo "error line $n: $line"
        fi
    done <"$1"
}

# alpm-hooks(5): one or more [Trigger] (Operation, one Type, Target), one [Action] (one When, one Exec).
valid_hook() {
    local fields triggers actions
    fields=$(hook_fields "$1")
    if grep -q '^error' <<<"$fields"; then grep '^error' <<<"$fields"; return 1; fi
    triggers=$(grep -c '^section Trigger$' <<<"$fields" || true)
    actions=$(grep -c '^section Action$' <<<"$fields" || true)
    [[ $triggers -ge 1 && $actions -eq 1 ]] || { echo "  $triggers trigger(s), $actions action(s)"; return 1; }
    awk '
        $1 == "section" { if (s == "Trigger" && (!op || type != 1 || !tg)) bad = 1; s = $2; op = type = tg = 0; next }
        $2 == "Operation" { op++; if ($3 !~ /^(Install|Upgrade|Remove)$/) bad = 1 }
        $2 == "Type" { type++; if ($3 !~ /^(Path|Package)$/) bad = 1 }
        $2 == "Target" { tg++ }
        $2 == "When" { when++; if ($3 !~ /^(PreTransaction|PostTransaction)$/) bad = 1 }
        $2 == "Exec" { ex++ }
        END { if (s == "Trigger" && (!op || type != 1 || !tg)) bad = 1; exit (bad || when != 1 || ex != 1) }
    ' <<<"$fields" || { echo "  a missing, repeated or unknown field value"; return 1; }
}
field() { hook_fields "$HOOKS/$1" | awk -v k="$2" '$2 == k { $1 = $2 = ""; sub(/^  /, ""); print }'; }

t_hooks() {
    expect "only the two hooks" test "$(cd "$HOOKS" && echo *)" == "$PAUSE_HOOK $RESUME_HOOK"
    expect "pause hook: alpm-hooks(5) fields" valid_hook "$HOOKS/$PAUSE_HOOK"
    expect "resume hook: alpm-hooks(5) fields" valid_hook "$HOOKS/$RESUME_HOOK"
    expect "pause before any other hook changes a file" test "$(field "$PAUSE_HOOK" When)" == PreTransaction
    expect "resume after the transaction" test "$(field "$RESUME_HOOK" When)" == PostTransaction
    expect "pause runs the guard" test "$(field "$PAUSE_HOOK" Exec)" == "/usr/lib/hyprnux/hyprnux-hyprland-reload-guard pause"
    expect "resume runs the guard" test "$(field "$RESUME_HOOK" Exec)" == "/usr/lib/hyprnux/hyprnux-hyprland-reload-guard resume"
    expect "a failed pause never aborts a transaction" bash -c '! grep -q AbortOnFail "$0"' "$HOOKS/$PAUSE_HOOK"
    local h
    for h in "$PAUSE_HOOK" "$RESUME_HOOK"; do
        expect "$h: Path trigger" test "$(field "$h" Type)" == Path
        expect "$h: installs, upgrades and removals" test "$(field "$h" Operation | paste -sd' ')" == "Install Upgrade Remove"
    done
    expect "same targets for both" test "$(field "$PAUSE_HOOK" Target)" == "$(field "$RESUME_HOOK" Target)"
    expect "the dirs the base config loads from" test "$(field "$PAUSE_HOOK" Target | paste -sd' ')" == \
        "usr/share/hyprnux/hyprland/* usr/share/hyprnux/hyprland.d/* etc/hyprnux/hyprland.d/* etc/xdg/hypr/*"
}

# The hyprnux-hyprland PKGBUILD's package() ($1 is its path) into WORK/pkg: what it installs, with which mode, and
# which of those paths the hooks' targets match (alpm matches like fnmatch without FNM_PATHNAME: `*` spans `/`, as
# [[ == ]] does). package() reads the licence from $startdir/../../LICENSE-GPL-3.0 and this package's files
# from $startdir/../hyprnux-configs. Next to this package, the recipe's own folder is that startdir. When the recipe
# is in the recipes folder of the checkout around the component, its folder has no code beside it, so the
# startdir is a small tree of WORK that has the same shape as a build tree. The recipe's own guard refuses a
# startdir that sits in a git checkout, so startdir is only set after the recipe is sourced, from `where`.
t_pkgbuild() {
    local recipe=$1 pkgdir="$WORK/pkg" where
    if [[ $(dirname -- "$recipe") -ef $PKG/../hyprnux-hyprland ]]; then
        where=$(cd "$PKG/../hyprnux-hyprland" && pwd)
    else
        rm -rf "$WORK/tree"
        mkdir -p "$WORK/tree/packages/hyprnux-hyprland"
        ln -s "$PKG" "$WORK/tree/packages/hyprnux-configs"
        cp "$PKG/LICENSE-GPL-3.0" "$WORK/tree/LICENSE-GPL-3.0"
        where=$WORK/tree/packages/hyprnux-hyprland
    fi
    rm -rf "$pkgdir"
    (
        set +u
        # shellcheck source=/dev/null
        source "$recipe"
        pkgdir=$pkgdir startdir=$where
        set -eu
        package
    ) >/dev/null
    local h
    for h in "$PAUSE_HOOK" "$RESUME_HOOK"; do
        expect "$h installed 0644" test "$("$REAL_STAT" -c %a "$pkgdir/usr/share/libalpm/hooks/$h")" == 644
        expect "$h installed as is" cmp -s "$HOOKS/$h" "$pkgdir/usr/share/libalpm/hooks/$h"
    done
    local guard="$pkgdir/usr/lib/hyprnux/hyprnux-hyprland-reload-guard"
    expect "guard installed 0755" test "$("$REAL_STAT" -c %a "$guard")" == 755
    expect "guard installed as is" cmp -s "$SCRIPT" "$guard"
    mapfile -t targets < <(field "$PAUSE_HOOK" Target)
    local path t hit bad=0
    while IFS= read -r path; do
        hit=0
        for t in "${targets[@]}"; do
            # shellcheck disable=SC2053  # $t is a glob on purpose
            [[ $path == $t ]] && hit=1
        done
        case $path in
            usr/share/hyprnux/hyprland/* | usr/share/hyprnux/hyprland.d/* | etc/hyprnux/hyprland.d/* | etc/xdg/hypr/*) want=1 ;;
            *) want=0 ;;
        esac
        [[ $hit == "$want" ]] || { echo "  $path: matched=$hit, loaded by the base=$want"; bad=1; }
    done < <(cd "$pkgdir" && find . -mindepth 1 \( -type d -printf '%P/\n' \) -o -printf '%P\n' | sort)
    expect "a target matches every installed file the base loads, and nothing else" test "$bad" -eq 0
    expect "the loop saw nested files" bash -c '[[ -f $0/usr/share/hyprnux/hyprland/defaults/binds/catalog.lua ]]' "$pkgdir"
    local dropin
    for dropin in hyprsunset.service.d/10-hyprnux.conf cliphist.service.d/10-hyprnux.conf; do
        expect "$dropin of systemd/ installed 0644" test "$("$REAL_STAT" -c %a "$pkgdir/usr/lib/systemd/user/$dropin")" == 644
        expect "$dropin of systemd/ installed as is" cmp -s "$PKG/systemd/$dropin" "$pkgdir/usr/lib/systemd/user/$dropin"
    done
}

bash -n "$SCRIPT"
check "usage: exit 2, nothing run" t_usage
check "pause: every running session of this user, stale/hyprlang/failing/hung ones skipped, exit 0" t_pause
check "resume: autoreload back on, one reload per reachable Lua session, exit 0" t_resume
check "nothing running: exit 0, silent" t_nothing_running
check "no hyprctl: exit 0" t_no_hyprctl
check "a user's own files and socket cost a bounded time; their control bytes never reach stderr" t_hostile
check "one time limit for all of a user's sessions" t_user_limit
check "in a chroot: exit 0, no session reached" t_chroot
if unshare -r true 2>/dev/null; then
    check "as root: each session through setpriv to its owner" t_as_root
else
    echo "SKIP as root: no user namespace (unshare -r)"
fi
check "hooks: alpm-hooks(5) fields, Pre/Post, same targets" t_hooks
# The recipe is next to this package or in the recipes folder of the checkout around it; when it is in neither,
# layout_recipe says so on stderr and this one check is left out, without a failure.
if recipe=$(layout_recipe hyprnux-hyprland); then
    check "PKGBUILD: hooks 0644, guard 0755, targets cover what the base loads, systemd/ drop-ins installed" t_pkgbuild "$recipe"
fi

echo "$passed passed, $failed failed"
[[ $failed -eq 0 ]]
