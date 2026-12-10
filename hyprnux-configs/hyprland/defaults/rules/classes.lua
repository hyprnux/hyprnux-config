global <const> *
-- Hyprnux window classes, in order: each entry is a class and the match tables of its windows.
-- What a class gets is in policies.lua; when two classes give one window the same effect, the
-- later class wins. Settings › Window rules adds windows to a class (window_classes).
return {
    { class = "file-dialog",
        { title = "^(Open File)(.*)$" },
        { title = "^(Select a File)(.*)$" },
        { title = "^(Open Folder)(.*)$" },
        { title = "^(Save As)(.*)$" },
        { title = "^(Library)(.*)$" },
        { title = "^(File Upload)(.*)$" },
        { title = "^(.*)(wants to save)$" },
        { title = "^(.*)(wants to open)$" },
    },
    -- Tools that float at 45% of the screen, centered.
    { class = "utility-md",
        { class = "^(pavucontrol)$" },
        { class = "^(org.pulseaudio.pavucontrol)$" },
        { class = "^(nm-connection-editor)$" },
        { class = "^(pavucontrol-qt)$" },
    },
    { class = "progress-dialog",
        { title = "^(Copying — Dolphin)$" },
    },
    { class = "pip",
        { title = "^([Pp]icture[-\\s]?[Ii]n[-\\s]?[Pp]icture)(.*)$" },
    },
    -- The small windows browsers show while sharing the screen: Chromium's "... is sharing your
    -- screen" bar, and Firefox's and Zen's "Sharing Indicator" (English and French titles).
    { class = "sharing-indicator",
        { title = ".*is sharing (a window|your screen).*" },
        { class = "^(zen|firefox|librewolf)$", title = "^.* (—|-) (Sharing Indicator|Indicateur de partage)$" },
    },
}
