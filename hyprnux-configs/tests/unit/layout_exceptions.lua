-- The layout conflicts the defaults accept (the base and the shell's drop-in together), each line
-- exactly as T.layout_conflicts writes it, grouped by why. Hyprland binds by key name or key code,
-- never per layout, so a default can only be moved for everyone: these layouts are rare enough that
-- moving a shortcut every other layout relies on would cost more than the conflict. A conflict not
-- listed here fails the tests, and so does a line here that matches no conflict.
return {
    {
        reason = "the shortcut memo opens on the \"/\" key with or without Shift; in bépo that key types f",
        "fr:bepo: SUPER + code:61 = SUPER + F",
        "fr:bepo_afnor: SUPER + code:61 = SUPER + F",
        "fr:bepo_latin9: SUPER + code:61 = SUPER + F",
    },
    {
        reason = "one-handed Dvorak puts letters on the digit row, where the workspace shortcuts are",
        "us:dvorak-l: SUPER + ALT + code:14 = SUPER + ALT + F",
        "us:dvorak-l: SUPER + ALT + code:15 = SUPER + ALT + M",
        "us:dvorak-l: SUPER + code:13 = SUPER + P",
        "us:dvorak-l: SUPER + code:14 = SUPER + F",
        "us:dvorak-l: SUPER + code:16 = SUPER + L",
        "us:dvorak-r: SUPER + ALT + code:16 = SUPER + ALT + M",
        "us:dvorak-r: SUPER + ALT + code:17 = SUPER + ALT + F",
        "us:dvorak-r: SUPER + code:15 = SUPER + L",
        "us:dvorak-r: SUPER + code:17 = SUPER + F",
        "us:dvorak-r: SUPER + code:18 = SUPER + P",
    },
    {
        reason = "Lithuanian and Latvian variants with letters on the digit row or the keys right of 0",
        "lt:lekp: SUPER + ALT + code:14 = SUPER + ALT + F",
        "lt:lekp: SUPER + code:14 = SUPER + F",
        "lt:lekp: SUPER + code:16 = SUPER + W",
        "lt:lekpa: SUPER + ALT + code:14 = SUPER + ALT + F",
        "lt:lekpa: SUPER + code:14 = SUPER + F",
        "lt:lekpa: SUPER + code:16 = SUPER + W",
        "lt:ratise: SUPER + code:20 = SUPER + W",
        "lt:std: SUPER + code:21 = SUPER + X",
        "lv:ergonomic: SUPER + ALT + code:21 = SUPER + ALT + F",
        "lv:ergonomic: SUPER + code:21 = SUPER + F",
    },
    {
        reason = "the shortcut memo opens on the \"/\" key with Shift too, and the hidden-windows rescue is SUPER + SHIFT + H; in these two Lithuanian variants that key types h",
        "lt:lekp: SUPER + SHIFT + code:61 = SUPER + SHIFT + H",
        "lt:lekpa: SUPER + SHIFT + code:61 = SUPER + SHIFT + H",
    },
    {
        reason = "Turkish E and Crimean Tatar put a letter on [ or on the key right of 0",
        "tr:e: SUPER + CTRL + code:34 = SUPER + CTRL + S",
        "ua:crh: SUPER + code:20 = SUPER + X",
        "ua:crh_f: SUPER + code:20 = SUPER + X",
    },
}
