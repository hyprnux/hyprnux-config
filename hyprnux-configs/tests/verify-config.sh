#!/usr/bin/env bash
# verify-config.sh — tier 3: real `Hyprland --verify-config` on the synthetic fixture homes of
# tests/fixtures/ (empty, user-shaped, broken, generated), plus one home that runs every
# desktop-sync vector through the base's desktop consumer. This is the real schema check for
# option names, rule fields and bind flags.
#
# Also two fresh-install checks: xdg-stub (Hyprland's own config lookup falls through to
# /etc/xdg/hypr/hyprland.lua, simulated with no root via XDG_CONFIG_DIRS, and ~/.config/hypr is
# still found for custom.lua even though the opened file lives elsewhere — F15) and skel-starter
# (what skel ships under ~/.config/hypr/ loads clean with nothing else present).
#
# Each home is a copy of the fixture (synthetic, never a real config) under OUT, with an entry
# ~/.config/hypr/hyprland.lua that requires this package's hyprland.lua and then prints the
# loader's per-step status to stderr (a positive control: the base ran, and how far).
# A fixture passes when Hyprland prints "config ok" and no step failed, or, when the fixture has
# an `expect` file, when the listed errors are exactly the ones reported, the listed steps are the
# only failed ones, and the listed lines were printed (the rest of the config still loaded).
#
#   tests/verify-config.sh              OUT defaults to ${XDG_CACHE_HOME:-$HOME/.cache}/hyprnux-configs/verify-config
#   VERIFY_CONFIG_OUT=<dir>             where the homes are built (never inside the package)
#   DESKTOP_VECTORS=<file>              desktop-sync vectors (default: this checkout's copy, else the
#                                       main checkout's, whichever has data-form desktop.lua vectors)
# Exit: 0 pass, 1 fail, 2 skip (Hyprland not installed, or no vectors for the desktop-vectors home
# while every fixture passed). Runs nothing but --verify-config.
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PKG=$(cd "$HERE/.." && pwd)
BASE="$PKG/hyprland"
# shellcheck source=layout.sh
source "$HERE/layout.sh"
# The checkout around this package, at either depth (see layout.sh); empty when there is none.
REPO=$(layout_root) || REPO=

if ! command -v Hyprland >/dev/null 2>&1; then
    echo "verify-config: Hyprland is not installed; skipping"
    exit 2
fi

if common=$(git -C "$PKG" rev-parse --path-format=absolute --git-common-dir 2>/dev/null); then
    MAIN=$(dirname "$common")
else
    MAIN=$REPO
fi
OUT=${VERIFY_CONFIG_OUT:-${XDG_CACHE_HOME:-$HOME/.cache}/hyprnux-configs/verify-config}
case "$OUT/" in "$PKG"/*) echo "verify-config: OUT must be outside the package ($OUT)" >&2; exit 1 ;; esac
mkdir -p "$OUT"
VECTORS_REL=packages/hyprnux-desktop-sync/docs/desktop-sync-vectors.json
if [[ -n ${DESKTOP_VECTORS:-} ]]; then
    VECTORS=$DESKTOP_VECTORS
else
    VECTORS=
    # This checkout's, else the main checkout's; in each, the toolkit's folder is in packages/ or, once that is a
    # component, in components/hyprnux-toolkit/. A checkout is only searched when there is one.
    for root in "$REPO" "$MAIN"; do
        [[ -n $root ]] || continue
        for candidate in "$root/$VECTORS_REL" \
            "$root/components/hyprnux-toolkit/hyprnux-desktop-sync/docs/desktop-sync-vectors.json"; do
            if [[ -f $candidate ]] && grep -q 'return {' "$candidate"; then VECTORS=$candidate; break 2; fi
        done
    done
    if [[ -z $VECTORS ]]; then
        # A neighbour that is here without its vectors file is a missing file, not a missing neighbour: it fails.
        # (A file in the old form is not data-form vectors; that case still skips, as it always did.)
        for root in "$REPO" "$MAIN"; do
            [[ -n $root ]] || continue
            for neighbour in "$root/packages/hyprnux-desktop-sync" \
                "$root/components/hyprnux-toolkit/hyprnux-desktop-sync"; do
                if [[ -d $neighbour && ! -f $neighbour/docs/desktop-sync-vectors.json ]]; then
                    echo "verify-config: $neighbour is here but has no docs/desktop-sync-vectors.json" >&2
                    exit 1
                fi
            done
        done
        echo "skipped: $VECTORS_REL is not in this repository" >&2
    fi
fi

write_entry() {   # $1 = home
    cat >"$1/.config/hypr/hyprland.lua" <<EOF
require("$BASE/hyprland")
local failed = {}
for _, s in ipairs(hyprnux.steps) do
    if s.status == "failed" then failed[#failed + 1] = s.id end
end
io.stderr:write(("HYPRNUX-VERIFY steps=%d failed=%d errors=%d binds=%d\\n"):format(#hyprnux.steps, #failed,
    #hyprnux.errors, hyprnux.lib.binds.count()))
for _, id in ipairs(failed) do io.stderr:write("HYPRNUX-FAILED " .. id .. "\\n") end
EOF
}

fresh_home() {   # $1 = name, $2 = fixture dir (may not exist) -> prints the home
    local home="$OUT/$1"
    rm -rf "$home"
    mkdir -p "$home/.config/hypr"
    if [[ -d $2/.config ]]; then cp -a "$2/.config/." "$home/.config/"; fi
    write_entry "$home"
    echo "$home"
}

LOG=""
RC=0
run_hyprland() {   # $1 = home; sets LOG and RC
    LOG="$1.log"
    set +e
    env -u XDG_CONFIG_HOME HOME="$1" timeout 30 Hyprland --verify-config --config "$1/.config/hypr/hyprland.lua" >"$LOG" 2>&1
    RC=$?
    set -e
}

# The errors Hyprland lists: the lines after "Config parsing result:", minus "config ok"; an
# indented line continues the error above it (a syntax error spans two lines).
listed_errors() {
    sed -n '/Config parsing result:/,$p' "$LOG" | tail -n +2 \
        | awk 'NF == 0 { next } /^[[:space:]]/ && n { buf = buf " " $0; next } { if (n) print buf; buf = $0; n = 1 } END { if (n) print buf }' \
        | grep -vx 'config ok' || true
}

overall=0
check_fixture() {   # $1 = name
    local name=$1 dir="$PKG/tests/fixtures/$1" home problems=()
    home=$(fresh_home "$name" "$dir")
    run_hyprland "$home"
    local errors failed verify
    errors=$(listed_errors)
    failed=$(grep '^HYPRNUX-FAILED ' "$LOG" | sed 's/^HYPRNUX-FAILED //' || true)
    verify=$(grep '^HYPRNUX-VERIFY ' "$LOG" || true)
    [[ -n $verify ]] || problems+=("the base did not finish loading (no HYPRNUX-VERIFY line)")

    local want_errors=() want_failed=() want_print=()
    if [[ -f $dir/expect ]]; then
        while IFS= read -r line; do
            case "$line" in
                "error "*) want_errors+=("${line#error }") ;;
                "failed "*) want_failed+=("${line#failed }") ;;
                "print "*) want_print+=("${line#print }") ;;
            esac
        done <"$dir/expect"
    fi

    if [[ ${#want_errors[@]} -eq 0 ]]; then
        [[ $RC -eq 0 ]] || problems+=("Hyprland exited $RC")
        grep -qx 'config ok' "$LOG" || problems+=("no \"config ok\"")
    fi
    local e w n matched
    while IFS= read -r e; do
        [[ -n $e ]] || continue
        matched=0
        for w in "${want_errors[@]}"; do [[ $e == *"$w"* ]] && matched=1; done
        [[ $matched -eq 1 ]] || problems+=("unexpected error: $e")
    done <<<"$errors"
    for w in "${want_errors[@]}"; do
        n=$(grep -cF -- "$w" <<<"$errors" || true)
        [[ $n -eq 1 ]] || problems+=("expected one error containing \"$w\", found $n")
    done
    while IFS= read -r e; do
        [[ -n $e ]] || continue
        matched=0
        for w in "${want_failed[@]}"; do [[ $e == *"$w" ]] && matched=1; done
        [[ $matched -eq 1 ]] || problems+=("step failed: $e")
    done <<<"$failed"
    for w in "${want_failed[@]}"; do
        grep -q -- "$w\$" <<<"$failed" || problems+=("step $w did not fail")
    done
    for w in "${want_print[@]}"; do
        grep -qF -- "$w" "$LOG" || problems+=("the config never printed \"$w\"")
    done

    if [[ ${#problems[@]} -eq 0 ]]; then
        echo "[PASS] $name: ${verify#HYPRNUX-VERIFY }$([[ -n $errors ]] && echo ", $(wc -l <<<"$errors") expected error(s)")"
    else
        echo "[FAIL] $name ($LOG)"
        printf '    %s\n' "${problems[@]}"
        overall=1
    fi
}

for fixture in empty user-shaped broken generated; do check_fixture "$fixture"; done

# xdg-stub: a fresh account has no ~/.config/hypr/hyprland.lua of its own, only the
# custom.lua skel ships (decision 2). XDG_CONFIG_DIRS stands in for /etc/xdg with no root needed:
# its hypr/hyprland.lua is this package's shipped stub (xdg/hypr/hyprland.lua), pointed at this
# checkout's own tree instead of /usr/share. Checks F15 two ways: Hyprland's own config lookup
# falls through to it, and package.path (set by lib/core.lua from XDG_CONFIG_HOME/HOME, not from
# the opened file's directory) still finds ~/.config/hypr/custom.lua.
check_xdg_stub() {
    local home="$OUT/xdg-stub" xdgroot="$OUT/xdg-stub-etc-xdg"
    rm -rf "$home" "$xdgroot"
    mkdir -p "$home/.config/hypr" "$xdgroot/hypr"
    sed "s#/usr/share/hyprnux/hyprland/hyprland#$BASE/hyprland#" "$PKG/xdg/hypr/hyprland.lua" >"$xdgroot/hypr/hyprland.lua"
    cat >"$home/.config/hypr/custom.lua" <<'EOF'
-- Canary for tests/verify-config.sh (xdg-stub): if this prints, package.path still resolved
-- ~/.config/hypr even though Hyprland opened /etc/xdg/hypr/hyprland.lua instead (F15).
io.stderr:write("HYPRNUX-XDG-STUB-CANARY\n")
EOF
    LOG="$home.log"
    set +e
    env -u XDG_CONFIG_HOME HOME="$home" XDG_CONFIG_DIRS="$xdgroot" timeout 30 Hyprland --verify-config >"$LOG" 2>&1
    RC=$?
    set -e
    local problems=()
    [[ $RC -eq 0 ]] || problems+=("Hyprland exited $RC")
    grep -qx 'config ok' "$LOG" || problems+=('no "config ok"')
    # The file Hyprland opened, in its own words: "Using lua config found at <file>" up to 0.57.1,
    # "Regular config at <file>" from 0.57.2. Either names the stub, or the lookup did not reach it.
    { grep -qF "Using lua config found at $xdgroot/hypr/hyprland.lua" "$LOG" \
        || grep -qF "Regular config at $xdgroot/hypr/hyprland.lua" "$LOG"; } \
        || problems+=("Hyprland did not fall through to XDG_CONFIG_DIRS's stub (F15)")
    grep -q '^HYPRNUX-XDG-STUB-CANARY$' "$LOG" \
        || problems+=("~/.config/hypr/custom.lua was not found (package.path)")
    if [[ ${#problems[@]} -eq 0 ]]; then
        echo "[PASS] xdg-stub: /etc/xdg fallback + ~/.config/hypr/custom.lua both resolve"
    else
        echo "[FAIL] xdg-stub ($LOG)"
        printf '    %s\n' "${problems[@]}"
        overall=1
    fi
}
check_xdg_stub

# skel-starter: a fresh account with nothing under ~/.config/hypr but what skel ships
# (skel/hypr/: custom.lua and the Terminal workspace's two files) — must load through the normal
# entry with zero errors reported (foot on PATH, as hyprnux-hyprland depends on it).
check_skel_starter() {
    local home
    home=$(fresh_home skel-starter /nonexistent)
    cp -r "$PKG/skel/hypr/." "$home/.config/hypr/"
    run_hyprland "$home"
    local errors
    errors=$(listed_errors)
    if [[ $RC -eq 0 ]] && grep -qx 'config ok' "$LOG" && [[ -z $errors ]] && grep -q '^HYPRNUX-VERIFY ' "$LOG"; then
        echo "[PASS] skel-starter: $(grep '^HYPRNUX-VERIFY ' "$LOG" | sed 's/^HYPRNUX-VERIFY //')"
    else
        echo "[FAIL] skel-starter ($LOG)"
        [[ -n $errors ]] && sed 's/^/    /' <<<"$errors"
        overall=1
    fi
}
check_skel_starter

# Every desktop-sync vector's desktop.lua through lib/consumers' desktop consumer, in one load.
check_desktop_vectors() {
    if [[ -z $VECTORS || ! -f $VECTORS ]]; then
        echo "[SKIP] desktop-vectors: no ${VECTORS:-$VECTORS_REL}"
        vectors_skipped=1
        return
    fi
    local home
    home=$(fresh_home desktop-vectors /nonexistent)
    local n
    n=$(lua - "$VECTORS" "$home/.config/hypr" "$HERE/hyprsim.lua" <<'EOF'
local vectors, dir, sim = arg[1], arg[2], arg[3]
local H = dofile(sim)
local f = assert(io.open(vectors, "rb"))
local doc = H.from_json(f:read("a"))
f:close()
os.execute("mkdir -p '" .. dir .. "/hyprnux'")
local n = 0
for _, v in ipairs(doc.vectors or {}) do
    -- The desktop.lua op's position isn't fixed (icon/cursor ops now follow it), so find it by
    -- path rather than assuming it's the last op.
    local op
    for _, o in ipairs(v.ops or {}) do
        if o.kind == "file" and o.path == "hypr/hyprnux/desktop.lua" then op = o; break end
    end
    if op and (op.content or ""):find("return {", 1, true) then
        n = n + 1
        local out = assert(io.open(("%s/hyprnux/desktop-%d.lua"):format(dir, n), "w"))
        out:write(op.content)
        out:close()
    end
end
local custom = assert(io.open(dir .. "/custom.lua", "w"))
custom:write(([[
-- Written by tests/verify-config.sh: every desktop-sync vector through the desktop consumer.
local consumers = require(hyprnux.base .. "/lib/consumers")
for i = 1, %d do
    local t, err = hyprnux.data("hyprnux/desktop-" .. i)
    if not t then
        hyprnux.report("desktop-" .. i, err or "missing")
    else
        for _, p in ipairs(consumers.desktop(t, hyprnux)) do hyprnux.report("desktop-" .. i, p) end
    end
end
io.stderr:write("HYPRNUX-DESKTOP-VECTORS %d\n")
]]):format(n, n))
custom:close()
print(n)
EOF
)
    if [[ $n -eq 0 ]]; then echo "[SKIP] desktop-vectors: no data-form desktop.lua in $VECTORS"; vectors_skipped=1; return; fi
    run_hyprland "$home"
    local errors
    errors=$(listed_errors)
    if [[ $RC -eq 0 ]] && grep -qx 'config ok' "$LOG" && grep -q "^HYPRNUX-DESKTOP-VECTORS $n\$" "$LOG" && [[ -z $errors ]]; then
        echo "[PASS] desktop-vectors: $n vector(s) applied, config ok ($VECTORS)"
    else
        echo "[FAIL] desktop-vectors ($LOG)"
        [[ -n $errors ]] && sed 's/^/    /' <<<"$errors"
        overall=1
    fi
}
vectors_skipped=0
check_desktop_vectors

# An incomplete run is a SKIP, never a PASS.
[[ $overall -eq 0 && $vectors_skipped -eq 1 ]] && overall=2
exit "$overall"
