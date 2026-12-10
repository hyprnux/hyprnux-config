#!/usr/bin/env bash
# hyprland-api/run.sh — tier 4: contract probes for the Hyprland behaviour the base relies on
# (design F1, F3, F5, F8, F9, the report trick, the preload hook over a wildcard require,
# hl.unbind's text match, hl.gesture's table action and "unset", which the welcome tour's swipe
# uses, and hl.gesture's refusal and unset rules, which lib/gestures and hyprsim rely on), run with
# the installed Hyprland's `--verify-config`. Run them on every
# Hyprland bump before promoting it.
#
# Each probe is a directory holding a config (`hyprland.lua`, plus the files it loads) and an
# `expect` file: `probes N` (how many PROBE lines it must print) and `error <text>` lines (the
# errors Hyprland must list, each as many times as its line is there, and nothing else). A probe passes when it prints
# N lines "PROBE <probe> <check>: PASS" and no FAIL.
#
#   tests/hyprland-api/run.sh [probe...]     OUT: HYPRLAND_API_OUT, default ${XDG_CACHE_HOME:-$HOME/.cache}/hyprnux-configs/hyprland-api
# Exit: 0 pass, 1 fail, 2 skip (Hyprland not installed). Runs nothing but --verify-config.
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PKG=$(cd "$HERE/../.." && pwd)

if ! command -v Hyprland >/dev/null 2>&1; then
    echo "hyprland-api: Hyprland is not installed; skipping"
    exit 2
fi
OUT=${HYPRLAND_API_OUT:-${XDG_CACHE_HOME:-$HOME/.cache}/hyprnux-configs/hyprland-api}
case "$OUT/" in "$PKG"/*) echo "hyprland-api: OUT must be outside the package ($OUT)" >&2; exit 1 ;; esac
mkdir -p "$OUT"

probes=("$@")
if [[ ${#probes[@]} -eq 0 ]]; then
    for d in "$HERE"/*/; do probes+=("$(basename "$d")"); done
fi

echo "Hyprland $(Hyprland --version 2>/dev/null | head -n1)"
overall=0
for probe in "${probes[@]}"; do
    dir="$HERE/$probe"
    home="$OUT/$probe"
    rm -rf "$home"
    mkdir -p "$home/.config/hypr"
    cp -a "$dir/." "$home/.config/hypr/"
    rm -f "$home/.config/hypr/expect"
    log="$home.log"
    set +e
    env -u XDG_CONFIG_HOME HOME="$home" timeout 30 Hyprland --verify-config --config "$home/.config/hypr/hyprland.lua" >"$log" 2>&1
    set -e

    problems=()
    want_probes=$(sed -n 's/^probes //p' "$dir/expect")
    passed=$(grep -c "^PROBE [^ ]* .*: PASS" "$log" || true)
    while IFS= read -r line; do problems+=("$line"); done < <(grep "^PROBE [^ ]* .*: FAIL" "$log" || true)
    [[ $passed -eq ${want_probes:-0} ]] || problems+=("$passed check(s) passed, expected ${want_probes:-0}")

    # an indented line continues the error above it (a syntax error spans two lines)
    errors=$(sed -n '/Config parsing result:/,$p' "$log" | tail -n +2 \
        | awk 'NF == 0 { next } /^[[:space:]]/ && n { buf = buf " " $0; next } { if (n) print buf; buf = $0; n = 1 } END { if (n) print buf }' \
        | grep -vx 'config ok' || true)
    mapfile -t want_errors < <(sed -n 's/^error //p' "$dir/expect")
    while IFS= read -r e; do
        [[ -n $e ]] || continue
        matched=0
        for w in "${want_errors[@]}"; do [[ $e == *"$w"* ]] && matched=1; done
        [[ $matched -eq 1 ]] || problems+=("unexpected error: $e")
    done <<<"$errors"
    for w in "${want_errors[@]}"; do
        want_n=$(grep -cxF -- "error $w" "$dir/expect")
        n=$(grep -cF -- "$w" <<<"$errors" || true)
        [[ $n -eq $want_n ]] || problems+=("expected $want_n error(s) containing \"$w\", found $n")
    done

    if [[ ${#problems[@]} -eq 0 ]]; then
        echo "[PASS] $probe: $passed check(s)"
    else
        echo "[FAIL] $probe ($log)"
        printf '    %s\n' "${problems[@]}"
        overall=1
    fi
done
exit "$overall"
