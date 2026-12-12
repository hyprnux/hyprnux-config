#!/usr/bin/env bash
# shellcheck disable=SC2154  # PKG is the caller's
# Sourced by the tests of this package that read something outside it. It needs PKG, the path of this package's
# folder, and defines two functions.
#
# This folder is packages/hyprnux-configs of a Hyprnux checkout or of a build tree. In the hyprnux-config component
# it is hyprnux-configs/, one folder deeper, and the component may sit at components/hyprnux-config of such a
# checkout, or stand alone, with no checkout around it. So no fixed count of `..` is right everywhere: the checkout
# is looked for at both depths. What is not there is said on stderr with `skipped: <path> is not in this
# repository`, and the caller goes on without it, never failing for it.
#
# layout_root: prints the root of the checkout around this folder, the folder that holds packages/hyprnux-shell,
# searched two folders up and then three. It returns 1, silently, when there is none.
#
# layout_recipe <package>: prints the path of the PKGBUILD of a sibling package: the one next to this folder (a
# checkout today, a build tree), else the one of the recipes folder of the checkout around the component
# (components/hyprnux-packages/<package>/PKGBUILD). It returns 1 after the `skipped:` line when there is none.
layout_root() {
    local up
    for up in "$PKG/../.." "$PKG/../../.."; do
        if [[ -d $up/packages/hyprnux-shell || -d $up/components/hyprnux-shell/hyprnux-shell ]]; then
            (cd -- "$up" && pwd)
            return 0
        fi
    done
    return 1
}

layout_recipe() {
    local name=${1:?layout_recipe: the package whose PKGBUILD the caller needs} root
    if [[ -f $PKG/../$name/PKGBUILD ]]; then
        printf '%s\n' "$PKG/../$name/PKGBUILD"
        return 0
    fi
    if root=$(layout_root) && [[ -f $root/components/hyprnux-packages/$name/PKGBUILD ]]; then
        printf '%s\n' "$root/components/hyprnux-packages/$name/PKGBUILD"
        return 0
    fi
    printf 'skipped: packages/%s/PKGBUILD is not in this repository\n' "$name" >&2
    return 1
}
