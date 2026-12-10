# extract FILE: unpack an archive, whatever its format (tar, bz2, gz, zip, rar, 7z, Z).
# Hyprnux's default, shipped by hyprnux-configs: a function of the same name in
# ~/.config/fish/functions/ replaces it.
function extract
    if not test -f $argv[1]
        echo "File not found: $argv[1]" >&2
        return 1
    end
    set -l cmd
    switch $argv[1]
        case '*.tar.bz2' '*.tar.gz' '*.tar.xz' '*.tar' '*.tbz2' '*.tgz'
            set cmd tar xf
        case '*.bz2'
            set cmd bunzip2
        case '*.gz'
            set cmd gunzip
        case '*.zip'
            set cmd unzip
        case '*.rar'
            set cmd unrar x
        case '*.7z'
            set cmd 7z x
        case '*.Z'
            set cmd uncompress
        case '*'
            echo "Unknown archive format: $argv[1]" >&2
            return 1
    end
    if not type -q $cmd[1]
        echo "extract needs $cmd[1] for $argv[1]: install the package that provides it." >&2
        return 1
    end
    $cmd $argv[1]
end
