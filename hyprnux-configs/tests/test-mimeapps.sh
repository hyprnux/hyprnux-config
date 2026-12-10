#!/usr/bin/env bash
# Tests the Hyprland session's default apps for files
# (airootfs/usr/share/applications/hyprland-mimeapps.list, which the package installs):
# its form, that each app is the first candidate of its role in hyprland/defaults/prefs.lua, and
# what GIO opens a file with, through stand-in .desktop files in a scratch XDG_DATA_DIRS (the real
# apps are not needed): the list in the Hyprland session, the user's own mimeapps.list over it,
# nothing of it in another session.
#   tests/test-mimeapps.sh [WORK]    WORK: a scratch directory (default: a new mktemp -d)
# Exit 2 (SKIP) without gio (glib2) or lua.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
PKG=$(cd "$HERE/.." && pwd)
SHARE=$(cd "$PKG/airootfs/usr/share" && pwd)
LIST="$SHARE/applications/hyprland-mimeapps.list"
if [[ $# -gt 0 ]]; then
    mkdir -p "$1"
    WORK=$(cd "$1" && pwd)
else
    WORK=$(mktemp -d)
    trap 'rm -rf "$WORK"' EXIT
fi
command -v gio >/dev/null || { echo "SKIP - gio is not installed (glib2)"; exit 2; }
LUA=$(command -v lua5.5 || command -v lua || true)
[[ -n $LUA ]] || { echo "SKIP - lua is not installed"; exit 2; }

passed=0 failed=0
ok() { echo "  ok   - $1"; passed=$((passed + 1)); }
ko() { echo "  FAIL - $1"; failed=$((failed + 1)); }

# Each .desktop the list names, and the program of the role it is the first candidate of.
declare -A ROLE_OF=(
    [org.gnome.TextEditor.desktop]=textEditor
    [org.gnome.Loupe.desktop]=imageViewer
    [org.gnome.Showtime.desktop]=mediaPlayer
    [io.bassi.Amberol.desktop]=audioPlayer
    [xreader.desktop]=documentViewer
    [org.gnome.FileRoller.desktop]=archiveManager
)
declare -A PROGRAM_OF=(
    [org.gnome.TextEditor.desktop]=gnome-text-editor
    [org.gnome.Loupe.desktop]=loupe
    [org.gnome.Showtime.desktop]=showtime
    [io.bassi.Amberol.desktop]=amberol
    [xreader.desktop]=xreader
    [org.gnome.FileRoller.desktop]=file-roller
)

# --- the file's form: comments, one [Default Applications] group, type=one .desktop
mapfile -t ENTRIES < <(grep -v -e '^#' -e '^$' -e '^\[Default Applications\]$' "$LIST")
groups=$(grep -c '^\[' "$LIST")
bad=0
for e in "${ENTRIES[@]}"; do
    [[ $e =~ ^[a-z]+/[-+.a-z0-9]+=[-A-Za-z0-9.]+\.desktop$ ]] || { echo "    not type=app.desktop: $e"; bad=1; }
done
if [[ $groups == 1 && $(grep -m1 '^\[' "$LIST") == "[Default Applications]" && $bad == 0 && ${#ENTRIES[@]} -gt 0 ]]; then
    ok "one [Default Applications] group, each line a type and one .desktop"
else ko "one [Default Applications] group, each line a type and one .desktop"; fi
dups=$(printf '%s\n' "${ENTRIES[@]%%=*}" | sort | uniq -d)
if [[ -z $dups ]]; then ok "each type named once"; else ko "each type named once: $dups"; fi

# --- each app is the first candidate of its role (prefs.lua), and nothing else is named
first_of() {
    "$LUA" -e "local p = assert(loadfile('$PKG/hyprland/defaults/prefs.lua'))(); local c = p.apps['$1'][1]
        print(type(c) == 'table' and c.command or c)"
}
named=$(printf '%s\n' "${ENTRIES[@]#*=}" | sort -u)
wrong=
for app in $named; do
    role=${ROLE_OF[$app]:-}
    if [[ -z $role ]]; then wrong+=" $app(no role)"; continue; fi
    [[ $(first_of "$role") == "${PROGRAM_OF[$app]}" ]] || wrong+=" $app($role starts with $(first_of "$role"))"
done
if [[ -z $wrong ]]; then ok "each app named is the first candidate of its role in prefs.lua"; else ko "each app named is the first candidate of its role in prefs.lua:$wrong"; fi
if [[ $(printf '%s\n' "$named" | wc -l) == "${#ROLE_OF[@]}" ]]; then
    ok "every role with a file type has its app in the list"
else ko "every role with a file type has its app in the list: $(echo $named)"; fi
# Audio goes to the audio player, never the video player; no app declares these three (README).
if ! grep -q -e '^audio/.*=org\.gnome\.Showtime\.desktop$' -e '^image/heif=' -e '^audio/ogg=' -e '^audio/opus=' "$LIST"; then
    ok "audio only for the audio player, and no image/heif, audio/ogg or audio/opus"
else ko "audio only for the audio player, and no image/heif, audio/ogg or audio/opus"; fi

# --- what GIO opens a file with: stand-in .desktop files declaring the list's types
APPS="$WORK/data/applications"
rm -rf "$WORK/data" "$WORK/home" && mkdir -p "$APPS" "$WORK/home/.config" "$WORK/home/.local/share" "$WORK/xdg-config"
for app in $named; do
    types=$(printf '%s\n' "${ENTRIES[@]}" | grep "=$app\$" | cut -d= -f1 | tr '\n' ';')
    printf '[Desktop Entry]\nType=Application\nName=%s\nExec=true %%U\nMimeType=%s\n' "${app%.desktop}" "$types" >"$APPS/$app"
done
# Another app declaring every type: GIO would pick it, or the first one it finds, without the list.
all=$(printf '%s\n' "${ENTRIES[@]%%=*}" | tr '\n' ';')
printf '[Desktop Entry]\nType=Application\nName=Other\nExec=true %%U\nMimeType=%s\n' "$all" >"$APPS/aaa-other.desktop"
cp "$LIST" "$WORK/data/applications/"
gio_default() {  # gio_default <type> <desktop>
    env -i HOME="$WORK/home" XDG_CONFIG_HOME="$WORK/home/.config" XDG_DATA_HOME="$WORK/home/.local/share" \
        XDG_CONFIG_DIRS="$WORK/xdg-config" XDG_DATA_DIRS="$WORK/data" XDG_CURRENT_DESKTOP="$2" PATH=/usr/bin \
        gio mime "$1" 2>&1 | sed -n '1s/.*: //p'
}
miss=
for e in "${ENTRIES[@]}"; do
    got=$(gio_default "${e%%=*}" Hyprland)
    [[ $got == "${e#*=}" ]] || miss+=" ${e%%=*}->$got"
done
if [[ -z $miss ]]; then ok "in the Hyprland session, GIO opens each type with the app the list names"; else ko "in the Hyprland session, GIO opens each type with the app the list names:$miss"; fi
printf '[Default Applications]\nimage/png=aaa-other.desktop\n' >"$WORK/home/.config/mimeapps.list"
if [[ $(gio_default image/png Hyprland) == aaa-other.desktop && $(gio_default image/jpeg Hyprland) == org.gnome.Loupe.desktop ]]; then
    ok "the user's ~/.config/mimeapps.list wins, type by type"
else ko "the user's ~/.config/mimeapps.list wins, type by type: $(gio_default image/png Hyprland)"; fi
rm "$WORK/home/.config/mimeapps.list"
if [[ $(gio_default application/pdf GNOME) != xreader.desktop || $(gio_default application/pdf "") != xreader.desktop ]]; then
    ok "another session does not read the Hyprland list"
else ko "another session does not read the Hyprland list"; fi

echo "$passed passed, $failed failed"
(( failed == 0 ))
