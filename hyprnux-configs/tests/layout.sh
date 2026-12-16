#!/usr/bin/env bash
# shellcheck disable=SC2154  # PKG is the caller's
# Sourced by tests/run-all.sh. It needs PKG, the path of this package's folder, and defines one function.
#
# This folder is packages/hyprnux-configs of a Hyprnux checkout or of a build tree. In the hyprnux-config component
# it is hyprnux-configs/, one folder deeper, and the component may sit at components/hyprnux-config of such a
# checkout, or stand alone, with no checkout around it. So no fixed count of `..` is right everywhere: the checkout
# is looked for at both depths.
#
# layout_root: prints the root of the checkout around this folder, the folder that holds packages/hyprnux-shell,
# searched two folders up and then three. It returns 1, silently, when there is none.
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
