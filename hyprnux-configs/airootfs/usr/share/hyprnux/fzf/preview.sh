# fzf's Ctrl+T preview in Hyprnux's fish defaults (vendor_conf.d/hyprnux.fish):
#   sh preview.sh PATH
# A file goes through bat in the desktop's light or dark colors; a folder, or a file bat cannot
# show, is listed by ls. bat cannot ask the terminal for its colors under fzf (fzf owns the
# terminal), so the mode comes from the desktop's color-scheme setting, read at each preview:
# a preview opened after a switch follows it. BAT_THEME, or a --theme line in bat's config file,
# wins; --theme-light and --theme-dark there pick the theme of each mode.
theme=
if [ -z "${BAT_THEME:-}" ] && ! grep -Eqs -- '^[[:space:]]*--theme([[:space:]=]|$)' "$(bat --config-file 2>/dev/null)"; then
    case $(gsettings get org.gnome.desktop.interface color-scheme 2>/dev/null) in
        "'prefer-light'") theme=light ;;
        "'prefer-dark'") theme=dark ;;
    esac
fi
bat --color=always ${theme:+--theme=$theme} --style=numbers --line-range=:200 -- "$1" 2>/dev/null || ls -A -- "$1"
