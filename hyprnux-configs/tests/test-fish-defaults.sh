#!/usr/bin/env bash
# Tests fish's Hyprnux defaults (airootfs/usr/share/fish/vendor_conf.d/hyprnux.fish,
# which the package installs) in interactive fish shells with a scratch HOME, XDG_CONFIG_HOME
# and XDG_DATA_HOME: the user's own fish configuration is never read. fish finds the defaults
# through XDG_DATA_DIRS, as it finds /usr/share/fish/vendor_conf.d.
#   tests/test-fish-defaults.sh [WORK]    WORK: a scratch directory (default: a new mktemp -d)
# FISH_TOOLS: a folder holding usr/bin/{zoxide,fzf,bat} and usr/share/fish (an unpacked copy of
# the three packages); default: the system's. Exit 2 (SKIP) without fish, or without the
# three tools.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
SHARE=$(cd "$HERE/../airootfs/usr/share" && pwd)
TOOLS=${FISH_TOOLS:-/}
if [[ $# -gt 0 ]]; then
    mkdir -p "$1"
    WORK=$(cd "$1" && pwd)
else
    WORK=$(mktemp -d)
    trap 'rm -rf "$WORK"' EXIT
fi
command -v fish >/dev/null || { echo "SKIP - fish is not installed"; exit 2; }
for tool in zoxide fzf bat; do
    [[ -x $TOOLS/usr/bin/$tool ]] || { echo "SKIP - no $tool in $TOOLS/usr/bin (set FISH_TOOLS)"; exit 2; }
done

# The system's programs but the three tools, for a shell without them.
BARE="$WORK/bare-bin"
rm -rf "$BARE" && mkdir -p "$BARE" "$WORK/tmp"
for p in /usr/bin/*; do
    case ${p##*/} in zoxide | fzf | bat) ;; *) ln -s "$p" "$BARE/${p##*/}" ;; esac
done

passed=0 failed=0
ok() { echo "  ok   - $1"; passed=$((passed + 1)); }
ko() { echo "  FAIL - $1"; failed=$((failed + 1)); }

# run <case> <path> <script> [VAR=value...]: an interactive fish of a fresh scratch home runs
# <script>; its output goes to $WORK/<case>.out, its errors to $WORK/<case>.err.
run() {
    local c=$1 path=$2 script=$3
    shift 3
    rm -rf "$WORK/$c" && mkdir -p "$WORK/$c/home" "$WORK/$c/config/fish/conf.d" "$WORK/$c/data"
    [[ -z ${SETUP:-} ]] || (cd "$WORK/$c" && eval "$SETUP")
    env -i HOME="$WORK/$c/home" XDG_CONFIG_HOME="$WORK/$c/config" XDG_DATA_HOME="$WORK/$c/data" \
        XDG_DATA_DIRS="$SHARE:$TOOLS/usr/share:/usr/share" TERM="${TERM_CASE:-xterm-256color}" \
        TMPDIR="$WORK/tmp" PATH="$path" "$@" fish -i -c "$script" >"$WORK/$c.out" 2>"$WORK/$c.err" || true
}
has() { grep -qxF -- "$2" "$WORK/$1.out"; }
quiet() { [[ ! -s $WORK/$1.err ]]; }
WITH="$TOOLS/usr/bin:$BARE"

# --- with the tools
run tools "$WITH" '
abbr --show
functions -q z zi; and echo zoxide
bind ctrl-r; bind ctrl-t; bind alt-c
echo "preview=$FZF_CTRL_T_OPTS"
mkdir -p ~/work/hyprnux-demo; cd ~/work/hyprnux-demo; cd ~; z demo; and echo "z=$PWD"'
for a in "abbr -a -- ll 'ls -l'" "abbr -a -- la 'ls -la'" "abbr -a -- g git" "abbr -a -- gst 'git status'" \
    "abbr -a -- ga 'git add'" "abbr -a -- gc 'git commit'" "abbr -a -- gd 'git diff'" "abbr -a -- gl 'git log --oneline'"; do
    if has tools "$a"; then ok "abbreviation: ${a#abbr -a -- }"; else ko "abbreviation: ${a#abbr -a -- }"; fi
done
# gs stays Ghostscript's command: no abbreviation hides it.
if ! grep -q -- "abbr -a -- gs " "$WORK/tools.out"; then ok "gs is left to Ghostscript"; else ko "gs is left to Ghostscript"; fi
if has tools zoxide && has tools "z=$WORK/tools/home/work/hyprnux-demo"; then
    ok "zoxide: z and zi exist, and z goes to a folder visited before"
else ko "zoxide: z and zi exist, and z goes to a folder visited before"; fi
if has tools "bind ctrl-r fzf-history-widget" && has tools "bind ctrl-t fzf-file-widget" && has tools "bind alt-c fzf-cd-widget"; then
    ok "fzf: Ctrl+R history, Ctrl+T files, Alt+C folders"
else ko "fzf: Ctrl+R history, Ctrl+T files, Alt+C folders"; fi
# The preview command fish's defaults give fzf's Ctrl+T: the preview script, run by sh.
PREVIEW="sh $SHARE/hyprnux/fzf/preview.sh {}"
if has tools "preview=--preview '$PREVIEW'"; then
    ok "Ctrl+T previews with the preview script"
else ko "Ctrl+T previews with the preview script"; fi
if quiet tools; then ok "no error at start"; else ko "no error at start: $(head -c 300 "$WORK/tools.err")"; fi

# The preview command as fzf runs it through the shell, in the folder Ctrl+T lists: {} becomes the
# picked path, relative and single-quoted. On a file, on a folder, and on names that start with
# "-", which bat and ls must read as names, not options.
P="$WORK/preview"
rm -rf "$P" && mkdir -p "$P/dir" "$P/-dash-dir"
printf 'hello from a file\n' >"$P/file.txt"
printf 'hello from a dash\n' >"$P/-dash.txt"
: >"$P/dir/inside"
: >"$P/-dash-dir/inside-dash"
# No terminal: bat must not wait on a question to one (it hangs under fzf).
NO_GS="$WORK/no-gsettings"
rm -rf "$NO_GS" && mkdir -p "$NO_GS"
preview() {
    (cd "$P" && env -u BAT_THEME BAT_CONFIG_PATH="$WORK/no-bat-config" PATH="${GS_DIR:-$NO_GS}:$WITH:/usr/bin" \
        timeout 10 "$1" -c "${PREVIEW//\{\}/\'$2\'}" 2>&1 </dev/null) || true
}
for sh in fish bash; do
    if [[ $(preview "$sh" file.txt) == *"hello from a file"* && $(preview "$sh" dir) == inside ]]; then
        ok "the preview shows a file with bat and lists a folder ($sh)"
    else ko "the preview shows a file with bat and lists a folder ($sh): [$(preview "$sh" file.txt)] [$(preview "$sh" dir)]"; fi
    if [[ $(preview "$sh" -dash.txt) == *"hello from a dash"* && $(preview "$sh" -dash-dir) == inside-dash ]]; then
        ok "a name starting with - is a name to bat and ls ($sh)"
    else ko "a name starting with - is a name to bat and ls ($sh): [$(preview "$sh" -dash.txt)] [$(preview "$sh" -dash-dir)]"; fi
done

# The desktop's color-scheme picks bat's light or dark theme; the user's BAT_THEME, or a
# --theme line in bat's config file, wins; without the setting bat keeps its own choice.
for mode in light dark; do
    mkdir -p "$WORK/gs-$mode"
    printf '#!/bin/sh\n[ "$*" = "get org.gnome.desktop.interface color-scheme" ] && echo "%s"\n' \
        "'prefer-$mode'" >"$WORK/gs-$mode/gsettings"
    chmod +x "$WORK/gs-$mode/gsettings"
done
mkdir -p "$WORK/gs-default"
printf '#!/bin/sh\necho "%s"\n' "'default'" >"$WORK/gs-default/gsettings"
chmod +x "$WORK/gs-default/gsettings"
bat_as() { (cd "$P" && BAT_CONFIG_PATH="$WORK/no-bat-config" PATH="$WITH:/usr/bin" \
    bat --color=always --style=numbers --line-range=:200 "$@" -- file.txt 2>&1) || true; }
LIGHT=$(bat_as --theme=light) DARK=$(bat_as --theme=dark) PLAIN=$(bat_as)
if [[ $LIGHT != "$DARK" ]] && [[ $(GS_DIR="$WORK/gs-light" preview bash file.txt) == "$LIGHT" ]] &&
    [[ $(GS_DIR="$WORK/gs-dark" preview bash file.txt) == "$DARK" ]]; then
    ok "the desktop's light or dark mode picks bat's light or dark theme"
else ko "the desktop's light or dark mode picks bat's light or dark theme"; fi
if [[ $(preview bash file.txt) == "$PLAIN" && $(GS_DIR="$WORK/gs-default" preview bash file.txt) == "$PLAIN" ]]; then
    ok "no color-scheme, or no gsettings: bat's own theme"
else ko "no color-scheme, or no gsettings: bat's own theme"; fi
ANSI=$(bat_as --theme=ansi)
printf -- '--theme="ansi"\n' >"$WORK/bat-config"
if [[ $(cd "$P" && BAT_THEME=ansi PATH="$WORK/gs-light:$WITH:/usr/bin" sh "$SHARE/hyprnux/fzf/preview.sh" file.txt </dev/null) == "$ANSI" ]] &&
    [[ $(cd "$P" && env -u BAT_THEME BAT_CONFIG_PATH="$WORK/bat-config" PATH="$WORK/gs-light:$WITH:/usr/bin" \
        sh "$SHARE/hyprnux/fzf/preview.sh" file.txt </dev/null) == "$ANSI" ]] && [[ $ANSI != "$LIGHT" ]]; then
    ok "the user's BAT_THEME or bat config --theme wins over the desktop's mode"
else ko "the user's BAT_THEME or bat config --theme wins over the desktop's mode"; fi

# --- the Linux console: the tools too (only the prompt and ls are left to fish there)
TERM_CASE=linux run console "$WITH" 'functions -q z; and echo zoxide; bind ctrl-r; abbr --query gst; and echo abbr'
if has console zoxide && has console "bind ctrl-r fzf-history-widget" && has console abbr && quiet console; then
    ok "in the console: z, the fzf keys and the abbreviations"
else ko "in the console: z, the fzf keys and the abbreviations"; fi

# --- what the user sets wins
SETUP='printf "%s\n" "abbr -a gst \"git stash\"" >config/fish/config.fish' \
    run user "$WITH" 'abbr --show | string match -e -- " gst "; echo "preview=$FZF_CTRL_T_OPTS"' \
    FZF_CTRL_T_OPTS=--no-preview
if has user "abbr -a -- gst 'git stash'" && has user "preview=--no-preview" && quiet user; then
    ok "the user's own abbreviation and FZF_CTRL_T_OPTS are kept"
else ko "the user's own abbreviation and FZF_CTRL_T_OPTS are kept"; fi

# --- an empty ~/.config/fish/conf.d/hyprnux.fish turns the defaults off
SETUP=': >config/fish/conf.d/hyprnux.fish' \
    run off "$WITH" 'abbr --query gst; and echo abbr; functions -q z; and echo zoxide; bind ctrl-r 2>/dev/null'
if ! has off abbr && ! has off zoxide && ! grep -q fzf "$WORK/off.out" && quiet off; then
    ok "an empty conf.d/hyprnux.fish: no abbreviation, no z, no fzf key"
else ko "an empty conf.d/hyprnux.fish: no abbreviation, no z, no fzf key"; fi

# --- without the tools: nothing of theirs, no error, the abbreviations still there
run bare "$BARE" 'functions -q z; and echo zoxide; bind ctrl-r 2>/dev/null; abbr --query gst; and echo abbr; echo "preview=$FZF_CTRL_T_OPTS"'
if ! has bare zoxide && ! grep -q fzf "$WORK/bare.out" && has bare abbr && has bare "preview=" && quiet bare; then
    ok "without zoxide, fzf and bat: no z, no fzf key, no preview, no error"
else ko "without zoxide, fzf and bat: no z, no fzf key, no preview, no error: $(head -c 300 "$WORK/bare.err")"; fi

# --- not interactive: nothing set
env -i HOME="$WORK/tools/home" XDG_CONFIG_HOME="$WORK/tools/config" XDG_DATA_HOME="$WORK/tools/data" \
    XDG_DATA_DIRS="$SHARE:$TOOLS/usr/share:/usr/share" TMPDIR="$WORK/tmp" PATH="$WITH" \
    fish -c 'abbr --query gst; and echo abbr; functions -q z; and echo zoxide' >"$WORK/script.out" 2>&1 || true
if [[ ! -s $WORK/script.out ]]; then ok "a fish script gets none of it"; else ko "a fish script gets none of it: $(cat "$WORK/script.out")"; fi

echo "$passed passed, $failed failed"
(( failed == 0 ))
