#!/usr/bin/env bash
# run-all.sh — every gate of packages/hyprnux-configs, one PASS/FAIL/SKIP line each.
#
#   unit             tests/unit/run.lua (Lua 5.5)                        tier 1
#   golden           tests/golden.lua: hyprsim snapshots of the synthetic fixtures   tier 2
#   verify-config    tests/verify-config.sh: Hyprland --verify-config on fixture homes   tier 3
#   hyprland-api     tests/hyprland-api/run.sh: Hyprland contract probes             tier 4
#   check-shortcuts  hyprnux-hyprland-settings check-shortcuts on this catalog + the shell's  tier 6
#   check-locales    hyprnux-settings --check-locales on settings.d/hyprnux-configs/locales
#   check-manifests  hyprnux-settings --check-manifests on settings.d (skipped by a binary without it)
#   catalog          defaults/binds/catalog.lua == tools/gen-catalog.lua(JSON)       tier 6
#   luac             luac -p (5.5) on every .lua; line 1 of every shipped one is `global <const> *`
#   systemd          systemd-analyze --user verify (offline) on systemd/: every unit, every drop-in
#                    through the unit it changes, every .wants link named after an existing unit
#   grep-gates       dofile, hl.timer, kept bind handles, subprocesses and sleep at load,
#                    hl.clear_crashed_lockscreen, end-4 references, ticket ids, skel/hypr/custom.lua
#                    has no active statement (every example is commented out)
#   brightness       tests/test-brightness.sh: the brightness keys' backlight pick, on fake /sys trees
#   fish-defaults    tests/test-fish-defaults.sh: fish's defaults (abbreviations, z, the fzf keys) in
#                    interactive fish shells with scratch homes (SKIP without fish, zoxide, fzf, bat)
#   mimeapps         tests/test-mimeapps.sh: the Hyprland session's default apps for files, through
#                    GIO and stand-in .desktop files (SKIP without gio or lua)
#   reload-guard     tests/test-reload-guard.sh: the pacman reload guard on fake hyprctl/setpriv and a
#                    fake /run/user tree, the hooks' alpm-hooks(5) fields, what PKGBUILD installs
#   input-watch      tests/test-input-watch.sh: the hot-plug watcher's loop on a fake udevadm and hyprctl,
#                    its unit, link and install glob
#   systemd-units    tests/test-systemd-units.sh: systemd-analyze verify of hyprnux-session.target finds no
#                    ordering cycle, and finds the one a restored After= on the path unit makes (SKIP
#                    without systemd-analyze)
#   autostart        tests/test-autostart.sh: hyprnux.autostart's command on private session buses in a
#                    container with no network (SKIP without docker or its image)
#   shellcheck       every .sh, when shellcheck is installed (bash -n otherwise)
#
# Scratch output goes to RUN_ALL_OUT (default ${XDG_CACHE_HOME:-$HOME/.cache}/hyprnux-configs/run-all),
# never inside the package. Optional inputs, passed through:
#   HYPRNUX_SETTINGS_BIN   the hyprnux-settings binary (default: PATH, then the checkouts' target/ dirs)
#   SHELL_SHORTCUTS_DIR    the shell's shortcuts.d (default: packages/hyprnux-shell/shortcuts.d of the checkout
#                          around this package; without one, check-shortcuts is skipped)
#   DESKTOP_VECTORS        desktop-sync vectors for verify-config and the unit tests
#   FISH_TOOLS             a folder with usr/bin/{zoxide,fzf,bat} and usr/share/fish (default: /)
# Exit: 0 when nothing FAILed (a SKIP does not fail the run), 1 otherwise.
set -uo pipefail   # not -e: every gate runs even when an earlier one fails

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PKG=$(cd "$HERE/.." && pwd)
# shellcheck source=layout.sh
source "$HERE/layout.sh"
# The checkout around this package, at either depth (see layout.sh); empty when there is none.
REPO=$(layout_root) || REPO=
if common=$(git -C "$PKG" rev-parse --path-format=absolute --git-common-dir 2>/dev/null); then
    MAIN=$(dirname "$common")
else
    MAIN=$REPO
fi
OUT=${RUN_ALL_OUT:-${XDG_CACHE_HOME:-$HOME/.cache}/hyprnux-configs/run-all}
case "$OUT/" in "$PKG"/*) echo "run-all: RUN_ALL_OUT must be outside the package ($OUT)" >&2; exit 1 ;; esac
mkdir -p "$OUT"
SHELL_SHORTCUTS_DIR=${SHELL_SHORTCUTS_DIR:-${REPO:+$REPO/components/hyprnux-shell/hyprnux-shell/shortcuts.d}}
# A build tree keeps the shell at packages/hyprnux-shell.
[[ -z $REPO || -d $SHELL_SHORTCUTS_DIR ]] || SHELL_SHORTCUTS_DIR=$REPO/packages/hyprnux-shell/shortcuts.d
if [[ -z ${SHORTCUTS_EXTRA:-} && -n $SHELL_SHORTCUTS_DIR && -f $SHELL_SHORTCUTS_DIR/hyprnux-shell.json ]]; then
    export SHORTCUTS_EXTRA="$SHELL_SHORTCUTS_DIR/hyprnux-shell.json"
fi
cd "$PKG" || exit 1

NAMES=()
STATUSES=()
record() {   # name rc: 0 PASS, 2 SKIP, anything else FAIL
    NAMES+=("$1")
    case "$2" in 0) STATUSES+=("PASS") ;; 2) STATUSES+=("SKIP") ;; *) STATUSES+=("FAIL") ;; esac
}
section() { echo; echo "== $1 =="; }

LUA=lua
LUAC=luac
if [[ $(lua -v 2>&1) != "Lua 5.5"* ]]; then LUA=lua5.5; LUAC=luac5.5; fi

# Shipped Lua: what PKGBUILD installs (the hyprland/ tree only — xdg/ and skel/ are entry/user
# files, not gated by the "global <const> *" rule below). Every Lua file: shipped + xdg + skel +
# tools + tests.
mapfile -t SHIPPED_LUA < <(find hyprland -name '*.lua' -type f | sort)
mapfile -t ALL_LUA < <(find hyprland xdg skel tools tests -name '*.lua' -type f -not -path 'tests/hyprland-api/*' -not -path 'tests/fixtures/*' | sort)
mapfile -t SHELL_FILES < <({ find hyprland tests -name '*.sh' -type f; find libalpm -type f ! -name '*.hook'; } | sort)

section "unit"
"$LUA" tests/unit/run.lua | tail -n 25
record unit "${PIPESTATUS[0]}"

section "golden"
"$LUA" tests/golden.lua
record golden $?

section "verify-config"
VERIFY_CONFIG_OUT="$OUT/verify-config" bash tests/verify-config.sh
record verify-config $?

section "hyprland-api"
HYPRLAND_API_OUT="$OUT/hyprland-api" bash tests/hyprland-api/run.sh
record hyprland-api $?

section "check-shortcuts"
# The Hyprland utility (settings-provider/, installed by hyprnux-hyprland): the
# categories come from every page of the checkout.
utility_bin() {
    if [[ -n ${HYPRNUX_HYPRLAND_SETTINGS_BIN:-} ]]; then echo "$HYPRNUX_HYPRLAND_SETTINGS_BIN"; return; fi
    if command -v hyprnux-hyprland-settings >/dev/null 2>&1; then command -v hyprnux-hyprland-settings; return; fi
    local candidates=()
    for kind in release debug; do
        [[ -x $PKG/settings-provider/target/$kind/hyprnux-hyprland-settings ]] && candidates+=("$PKG/settings-provider/target/$kind/hyprnux-hyprland-settings")
    done
    for root in "$REPO" "$MAIN"; do
        [[ -n $root ]] || continue
        for kind in release debug; do
            [[ -x $root/packages/hyprnux-configs/settings-provider/target/$kind/hyprnux-hyprland-settings ]] && candidates+=("$root/packages/hyprnux-configs/settings-provider/target/$kind/hyprnux-hyprland-settings")
        done
    done
    [[ ${#candidates[@]} -gt 0 ]] && ls -t "${candidates[@]}" | head -n 1
}
UTILITY=$(utility_bin)
if [[ -z $UTILITY ]]; then
    echo "no hyprnux-hyprland-settings binary (set HYPRNUX_HYPRLAND_SETTINGS_BIN); skipping"
    record check-shortcuts 2
elif [[ -z $SHELL_SHORTCUTS_DIR ]]; then
    echo "skipped: packages/hyprnux-shell/shortcuts.d is not in this repository" >&2
    record check-shortcuts 2
else
    echo "$UTILITY"
    page_args=()
    own_pages=
    if [[ -n $REPO ]]; then
        for d in "$REPO"/packages/*/settings.d "$REPO"/components/hyprnux-shell/*/settings.d; do
            [[ -d $d ]] || continue
            page_args+=(--pages "$d")
            [[ $d -ef $PKG/settings.d ]] && own_pages=1
        done
    fi
    # This package's pages are in the checkout's packages/ today; in the component they are not.
    [[ -n $own_pages ]] || page_args+=(--pages "$PKG/settings.d")
    timeout 120 "$UTILITY" check-shortcuts "${page_args[@]}" "$PKG/shortcuts.d" "$SHELL_SHORTCUTS_DIR"
    record check-shortcuts $?
fi

settings_bin() {
    if [[ -n ${HYPRNUX_SETTINGS_BIN:-} ]]; then echo "$HYPRNUX_SETTINGS_BIN"; return; fi
    if command -v hyprnux-settings >/dev/null 2>&1; then command -v hyprnux-settings; return; fi
    local candidates=()
    for root in "$REPO" "$MAIN"; do
        [[ -n $root ]] || continue
        for kind in release debug; do
            [[ -x $root/packages/hyprnux-settings/target/$kind/hyprnux-settings ]] && candidates+=("$root/packages/hyprnux-settings/target/$kind/hyprnux-settings")
        done
    done
    [[ ${#candidates[@]} -gt 0 ]] && ls -t "${candidates[@]}" | head -n 1
}
BIN=$(settings_bin)

section "check-locales"
if [[ -z $BIN ]]; then
    echo "no hyprnux-settings binary (set HYPRNUX_SETTINGS_BIN); skipping"
    record check-locales 2
else
    timeout 120 "$BIN" --check-locales "$PKG/settings.d/hyprnux-configs/locales" | tail -n 6
    record check-locales "${PIPESTATUS[0]}"
fi

section "check-manifests"
# With no display: a binary that does not know the flag would otherwise open the Settings window.
if [[ -z $BIN ]]; then
    echo "no hyprnux-settings binary (set HYPRNUX_SETTINGS_BIN); skipping"
    record check-manifests 2
elif ! grep -aq -- '--check-manifests' "$BIN"; then
    echo "$BIN has no --check-manifests (older build); skipping"
    record check-manifests 2
else
    env -u WAYLAND_DISPLAY -u DISPLAY timeout 120 "$BIN" --check-manifests "$PKG/settings.d" | tail -n 6
    record check-manifests "${PIPESTATUS[0]}"
fi

section "catalog"
"$LUA" tools/gen-catalog.lua --check
record catalog $?

section "luac"
rc=0
for f in "${ALL_LUA[@]}"; do "$LUAC" -p "$f" || rc=1; done
for f in "${SHIPPED_LUA[@]}"; do
    if [[ $(head -n 1 "$f") != "global <const> *" ]]; then echo "$f: line 1 is not 'global <const> *'"; rc=1; fi
done
echo "${#ALL_LUA[@]} file(s) compiled, ${#SHIPPED_LUA[@]} shipped"
record luac "$rc"

section "systemd"
# Offline, against this package and the vendor units only (never the running manager, never the
# units of your home): systemd/ and /usr/lib/systemd/user form the whole search path, so the
# drop-ins and .wants links of systemd/ apply and a file under ~/.config/systemd changes nothing.
if ! command -v systemd-analyze >/dev/null 2>&1; then
    echo "systemd-analyze not installed; skipping"
    record systemd 2
else
    rc=0
    UNITS=$PKG/systemd
    VENDOR=/usr/lib/systemd/user
    found() { [[ -e $UNITS/$1 || -e $VENDOR/$1 ]]; }
    verify() {   # a unit file or name; systemd-analyze exits 0 on warnings, so any output fails
        local out
        out=$(SYSTEMD_UNIT_PATH="$UNITS:$VENDOR" systemd-analyze --user verify --man=no "$1" 2>&1) || rc=1
        [[ -n $out ]] && { sed 's/^/    /' <<<"$out"; rc=1; }
    }
    n=0
    # every unit file (a template is checked through the instances its drop-ins name)
    while IFS= read -r f; do
        verify "$f"
        n=$((n + 1))
    done < <(find "$UNITS" -maxdepth 1 -type f -name '*.*' ! -name '*@.*' | sort)
    # every drop-in, through the unit it changes: ours, a vendor unit, or an instance of our template
    while IFS= read -r d; do
        unit=$(basename "$d" .d)
        if [[ $unit == *@?*.* ]]; then
            template="${unit%%@*}@.${unit##*.}"
            [[ -f $UNITS/$template ]] || { echo "  $unit.d: no template $template in systemd/"; rc=1; continue; }
        elif ! found "$unit"; then
            echo "  $unit.d: $unit is neither in systemd/ nor installed (a missing depends=, or a typo)"; rc=1; continue
        fi
        verify "$unit"
        n=$((n + 1))
    done < <(find "$UNITS" -mindepth 1 -maxdepth 1 -type d -name '*.d' | sort)
    # every vendor link: named after its unit, pointing at ../<unit>, and the unit exists
    while IFS= read -r l; do
        unit=$(basename "$l")
        if [[ $(readlink "$l") != "../$unit" ]]; then
            echo "  ${l#"$UNITS"/}: points at $(readlink "$l"), not ../$unit"; rc=1
        elif ! found "$unit"; then
            echo "  ${l#"$UNITS"/}: $unit is neither in systemd/ nor installed (a missing depends=, or a typo)"; rc=1
        fi
    done < <(find "$UNITS" -path '*.wants/*' | sort)
    [[ $rc -eq 0 ]] && echo "$n unit(s) verified, no warning"
    record systemd "$rc"
fi

section "grep-gates"
rc=0
gate() {   # label, then grep arguments; a match fails the gate
    local label=$1 hits
    shift
    if hits=$(grep -rnE "$@" 2>/dev/null); then
        echo "[$label]"
        sed 's/^/    /' <<<"$hits"
        rc=1
    fi
}
gate "dofile in shipped Lua" '\bdofile\b' hyprland --include='*.lua'
gate "hl.timer in shipped Lua" 'hl\.timer' hyprland --include='*.lua'
gate "a kept bind handle" '=[[:space:]]*hl\.bind\(' hyprland --include='*.lua'
gate "a subprocess at load" 'io\.popen|os\.execute' hyprland --include='*.lua'
gate "hl.clear_crashed_lockscreen" 'clear_crashed_lockscreen' hyprland shortcuts.d
# The recipe of hyprnux-hyprland is next to this package or in the recipes folder of the checkout around it; when it
# is in neither, the two gates below go on without it.
RECIPE=()
if recipe=$(layout_recipe hyprnux-hyprland); then RECIPE=("$recipe"); fi
gate "end-4 reference" 'end-4|end4|illogical|quickshell/ii|\.config/hypr/hyprland/' hyprland shortcuts.d systemd libalpm tools PKGBUILD CONTRIBUTING.md "${RECIPE[@]}"
gate "ticket id" '\b(SHELL|OS|SET|INT|UI|PKG|ISO|DROP)-[0-9]+\b|\bD[0-9]+\b|\bI[0-9]{1,2}\b' hyprland shortcuts.d systemd libalpm tools tests skel xdg CONTRIBUTING.md PKGBUILD "${RECIPE[@]}"
# sleep only inside a command handed to Hyprland (an exec_cmd("…") call, or a catalog row's
# fn = "exec_cmd"), never at load. A Lua comment may say the word: a
# line that is only a comment is skipped, and so is a trailing comment on a line with no quote
# before it (a line with a string keeps its whole text, so a real call is never hidden).
sleep_calls() {   # stdin: grep -n output ("file:line:text"); prints the lines that still say sleep
    awk '{
        text = $0; sub(/^[^:]*:[0-9]+:/, "", text)
        if (text ~ /^[[:space:]]*--/) next
        if (text !~ /["\x27]/) sub(/--.*$/, "", text)
        if (text ~ /(^|[^A-Za-z0-9_])sleep([^A-Za-z0-9_]|$)/) print
    }'
}
if hits=$(grep -rnE '\bsleep\b' hyprland --include='*.lua' | grep -vE 'exec_cmd\("|fn = "exec_cmd"' | sleep_calls | grep .); then
    echo "[sleep at load]"; sed 's/^/    /' <<<"$hits"; rc=1
fi
# skel's starter is comments and blank lines only: every example a new account sees is inert.
if hits=$(grep -nvE '^[[:space:]]*(--.*)?$' skel/hypr/custom.lua); then
    echo "[skel/hypr/custom.lua has an active statement]"; sed 's/^/    /' <<<"$hits"; rc=1
fi
[[ $rc -eq 0 ]] && echo "no match"
record grep-gates "$rc"

section "brightness"
rm -rf "$OUT/brightness"
bash tests/test-brightness.sh "$OUT/brightness" | tail -n 12
record brightness "${PIPESTATUS[0]}"

section "fish-defaults"
rm -rf "$OUT/fish-defaults"
bash tests/test-fish-defaults.sh "$OUT/fish-defaults" | tail -n 25
record fish-defaults "${PIPESTATUS[0]}"

section "mimeapps"
rm -rf "$OUT/mimeapps"
bash tests/test-mimeapps.sh "$OUT/mimeapps" | tail -n 12
record mimeapps "${PIPESTATUS[0]}"

section "reload-guard"
rm -rf "$OUT/reload-guard"
bash tests/test-reload-guard.sh "$OUT/reload-guard" | tail -n 12
record reload-guard "${PIPESTATUS[0]}"

section "input-watch"
rm -rf "$OUT/input-watch"
bash tests/test-input-watch.sh "$OUT/input-watch" | tail -n 12
record input-watch "${PIPESTATUS[0]}"

section "systemd-units"
rm -rf "$OUT/systemd-units"
bash tests/test-systemd-units.sh "$OUT/systemd-units" | tail -n 70
record systemd-units "${PIPESTATUS[0]}"

section "autostart"
rm -rf "$OUT/autostart"
bash tests/test-autostart.sh "$OUT/autostart" | tail -n 12
record autostart "${PIPESTATUS[0]}"

section "shellcheck"
if command -v shellcheck >/dev/null 2>&1; then
    shellcheck "${SHELL_FILES[@]}"
    record shellcheck $?
else
    rc=0
    for f in "${SHELL_FILES[@]}"; do bash -n "$f" || rc=1; done
    echo "shellcheck not installed; bash -n on ${#SHELL_FILES[@]} file(s): $([[ $rc -eq 0 ]] && echo ok || echo FAILED)"
    [[ $rc -eq 0 ]] && record shellcheck 2 || record shellcheck 1
fi

echo
echo "== Summary =="
overall=0
for i in "${!NAMES[@]}"; do
    printf '[%s] %s\n' "${STATUSES[$i]}" "${NAMES[$i]}"
    [[ ${STATUSES[$i]} == FAIL ]] && overall=1
done
exit "$overall"
