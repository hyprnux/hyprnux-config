#!/usr/bin/env bash
# Runs the command hyprnux.autostart gives Hyprland (lib/apps autostart_command, made here by Lua
# from the real file) with sh -c, as Hyprland's exec does, in a container with no network, each case
# on a private session bus of its own (dbus-run-session): the shell's name already there, there
# after 3 s, never there (the app starts after the 10 s wait), no gdbus on PATH, no session bus.
# The app is a fake that writes when it started and the words it got. Nothing reaches a real bus.
#   tests/test-autostart.sh [WORK]    WORK: a scratch directory (default: a new mktemp -d)
# HYPRNUX_TEST_IMAGE: a local image with sh, gdbus, dbus-run-session and dbus-test-tool (default
# hyprnux-container-bench:latest). Exit 0 all passed, 1 a failure, 2 skipped (no docker, image or Lua).
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
PKG=$(cd "$HERE/.." && pwd)
IMAGE=${HYPRNUX_TEST_IMAGE:-hyprnux-container-bench:latest}
if [[ $# -gt 0 ]]; then
    mkdir -p "$1"
    WORK=$(cd "$1" && pwd)
else
    WORK=$(mktemp -d)
    trap 'rm -rf "$WORK"' EXIT
fi

LUA=lua
[[ $(lua -v 2>&1) == "Lua 5.5"* ]] || LUA=lua5.5
command -v "$LUA" >/dev/null || { echo "SKIP: no Lua 5.5"; exit 2; }
command -v docker >/dev/null || { echo "SKIP: no docker"; exit 2; }
docker image inspect "$IMAGE" >/dev/null 2>&1 || { echo "SKIP: no image $IMAGE (HYPRNUX_TEST_IMAGE)"; exit 2; }
if ! docker run --rm --network none "$IMAGE" sh -c 'command -v gdbus && command -v dbus-run-session && command -v dbus-test-tool' >/dev/null 2>&1; then
    echo "SKIP: $IMAGE lacks gdbus, dbus-run-session or dbus-test-tool"
    exit 2
fi

# The command, from the real lib/apps.lua, for a fake app whose words need quoting.
APPS="$PKG/hyprland/lib/apps.lua" "$LUA" -e 'local apps = dofile(os.getenv("APPS")); io.write(apps.autostart_command({ "/w/app", [[it'"'"'s]], "a b", "$HOME" }), "\n")' \
    > "$WORK/cmd"
mkdir -p "$WORK/w/empty"
cat > "$WORK/w/app" <<'EOF'
#!/bin/sh
# The fake app: when it started (ms since the case began) and its words, one per line.
now=$(/usr/bin/date +%s%3N)
{ echo "$((now - $(/usr/bin/cat /w/t0)))"; for a in "$@"; do echo "$a"; done; } > /w/out
EOF
chmod 755 "$WORK/w/app"
cat > "$WORK/w/case.sh" <<'EOF'
#!/bin/bash
# case.sh <case>: runs the command once in that case; /w/out is what the app wrote.
set -u
rm -f /w/out
cmd=$(cat /w/cmd)
owner() { dbus-test-tool black-hole --session --name=org.hyprnux.Shell.Ready & }
date +%s%3N > /w/t0
case $1 in
    present) owner; gdbus wait --session --timeout 5 org.hyprnux.Shell.Ready; date +%s%3N > /w/t0; sh -c "$cmd" ;;
    late) ( sleep 3; owner; wait ) & sh -c "$cmd" ;;
    absent) sh -c "$cmd" ;;
    no-gdbus) env PATH=/w/empty /bin/sh -c "$cmd" ;;
    no-bus) env -u DBUS_SESSION_BUS_ADDRESS sh -c "$cmd" ;;
esac
EOF
chmod 755 "$WORK/w/case.sh"
cp "$WORK/cmd" "$WORK/w/cmd"

pass=0 fail=0
check() { # check <name> <condition>
    if eval "$2"; then pass=$((pass + 1)); echo "PASS $1"; else fail=$((fail + 1)); echo "FAIL $1"; fi
}
run() { # run <case> [bus]: the case in a fresh container, on a private session bus unless bus=none; MS, WORDS
    local wrap=(dbus-run-session --) out
    [[ ${2:-} != none ]] || wrap=()
    rm -f "$WORK/w/out"
    docker run --rm --network none --user "$(id -u):$(id -g)" -v "$WORK/w:/w" "$IMAGE" timeout 30 "${wrap[@]}" /w/case.sh "$1" > "$WORK/$1.log" 2>&1 || true
    out=$(cat "$WORK/w/out" 2>/dev/null || true)
    MS=$(sed -n 1p <<< "$out")
    WORDS=$(sed 1d <<< "$out" | paste -sd'|')
    MS=${MS:-none}
}
words='it'"'"'s|a b|$HOME'

check "the command waits for the shell's name, 10 s at most, then execs the app whatever the wait gave" \
    '[[ $(cat "$WORK/cmd") == "gdbus wait --session --timeout 10 org.hyprnux.Shell.Ready >/dev/null 2>&1; exec '"'"'/w/app'"'"' "* ]]'
run present
check "name already on the bus: the app starts at once, with its words as given" '[[ $MS != none ]] && (( MS < 2000 )) && [[ $WORDS == "$words" ]]'
run late
check "name taken after 3 s: the app starts then, not before" '[[ $MS != none ]] && (( MS >= 2900 && MS < 8000 )) && [[ $WORDS == "$words" ]]'
run absent
check "name never taken: the app starts once the 10 s are up" '[[ $MS != none ]] && (( MS >= 9800 && MS < 15000 )) && [[ $WORDS == "$words" ]]'
run no-gdbus
check "no gdbus on PATH: the app starts at once anyway" '[[ $MS != none ]] && (( MS < 2000 )) && [[ $WORDS == "$words" ]]'
run no-bus none
check "no session bus: the app starts at once anyway" '[[ $MS != none ]] && (( MS < 2000 )) && [[ $WORDS == "$words" ]]'

echo "$pass passed, $fail failed"
(( fail == 0 ))
