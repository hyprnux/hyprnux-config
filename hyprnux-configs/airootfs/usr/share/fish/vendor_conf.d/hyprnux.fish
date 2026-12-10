# Hyprnux's fish defaults: no greeting, the prompt (starship), ls (eza), z (zoxide),
# the fzf keys, a few abbreviations, EDITOR, ~/.local/bin and the autosuggestion.
# fish loads this file itself, from its vendor directory, before your own config. It is
# shipped by hyprnux-configs and replaced on every upgrade: do not edit it.
#
# Put your own lines in ~/.config/fish/config.fish: it runs after this file, so what it
# sets wins. To drop these defaults, create a file of the same name,
# ~/.config/fish/conf.d/hyprnux.fish (an empty one is enough): fish then skips this one.
# The functions mkcd and extract are not in this file: they load on first use from
# /usr/share/fish/vendor_functions.d/. A function of the same name in
# ~/.config/fish/functions/ replaces one.

# Greeting and autosuggestion only matter to a person at the prompt. fish's own greeting
# is turned off (an empty fish_greeting); a greeting or an autosuggestion you set yourself,
# even with `set -U fish_greeting "..."`, is kept.
if status is-interactive
    set -q fish_greeting
    or set -g fish_greeting
    set -q fish_autosuggestion_enabled
    or set -g fish_autosuggestion_enabled 1
end

# The prompt and ls, in a graphical terminal only: the Linux console (TERM=linux) has no
# icon font, so it keeps fish's own prompt and ls. Each one needs its program (starship,
# eza) and steps aside for yours: a ~/.config/fish/functions/fish_prompt.fish (also what
# `fish_config prompt save` writes) or a ~/.config/fish/functions/ls.fish.
if status is-interactive; and test "$TERM" != linux
    # The prompt: starship, with Hyprnux's look (/usr/share/hyprnux/starship/starship.toml)
    # unless you have your own ~/.config/starship.toml or set STARSHIP_CONFIG. A finished
    # command's prompt shrinks to its last character (starship's transient prompt).
    if type -q starship; and not test -e $__fish_config_dir/functions/fish_prompt.fish
        # (starship itself reads STARSHIP_CONFIG, else ~/.config/starship.toml, whatever
        # XDG_CONFIG_HOME says.)
        if not set -q STARSHIP_CONFIG; and not test -e $HOME/.config/starship.toml
            set -gx STARSHIP_CONFIG /usr/share/hyprnux/starship/starship.toml
        end
        function starship_transient_prompt_func
            starship module character
        end
        starship init fish | source
        enable_transience
    end

    # ls lists with icons (eza --icons); any option of eza works.
    if type -q eza; and not test -e $__fish_config_dir/functions/ls.fish
        function ls --wraps eza --description 'List files with eza --icons (Hyprnux default)'
            eza --icons $argv
        end
    end
end

# Tools for any terminal, the Linux console included, each one when its program is
# installed:
# - zoxide: `z <part of a name>` goes to the folder you use most that matches, `zi` picks
#   it from a list;
# - fzf: Ctrl+R searches the history, Ctrl+T inserts files and folders, Alt+C goes into a
#   folder. Ctrl+T previews a file with bat, in the desktop's light or dark colors,
#   unless you set FZF_CTRL_T_OPTS yourself;
# - abbreviations: a short word fish turns into its command when you type a space or press
#   Return. `abbr --erase <name>` in your config.fish removes one, `abbr -a` there changes it.
if status is-interactive
    if type -q zoxide
        zoxide init fish | source
    end
    if type -q fzf; and functions -q fzf_key_bindings
        # The preview script (../../hyprnux/fzf/preview.sh) shows a file with bat in the
        # desktop's light or dark colors.
        set -l preview (path resolve (status dirname)/../../hyprnux/fzf/preview.sh)
        if type -q bat; and test -r $preview; and not set -q FZF_CTRL_T_OPTS
            set -gx FZF_CTRL_T_OPTS "--preview 'sh $preview {}'"
        end
        fzf_key_bindings
    end
    abbr -a ll 'ls -l'
    abbr -a la 'ls -la'
    abbr -a g git
    abbr -a gst 'git status'
    abbr -a ga 'git add'
    abbr -a gc 'git commit'
    abbr -a gd 'git diff'
    abbr -a gl 'git log --oneline'
end

# Environment variables. The browser is xdg-open's (mimeapps) and the
# terminal xdg-terminal-exec's (Settings › Default apps); EDITOR, when unset,
# is the first installed editor.
if not set -q EDITOR
    for e in nvim vim nano
        if type -q $e
            set -gx EDITOR $e
            break
        end
    end
end

# Path additions
fish_add_path ~/.local/bin
