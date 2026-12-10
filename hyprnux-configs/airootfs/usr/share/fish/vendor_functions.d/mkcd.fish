# mkcd DIR: make a directory, and every missing parent, then go into it.
# Hyprnux's default, shipped by hyprnux-configs: a function of the same name in
# ~/.config/fish/functions/ replaces it.
function mkcd
    mkdir -p $argv[1] && cd $argv[1]
end
