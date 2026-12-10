global <const> *
-- Hyprnux preferences: the candidate commands of each app role, and the size of a workspace group.
-- `apps`: for each app role, the candidates in order of preference. The first installed one is
-- used unless Settings' choice (hyprnux/settings.lua `apps`) names another.
-- Hyprnux's own defaults come first (foot, nemo, zen-browser), then the apps the distribution
-- packages, then the others.
-- A command line counts as installed when its program is on PATH; a { command, requires }
-- candidate needs every program in `requires`.
-- A terminal program (nvim, micro, yazi, btop) opens through xdg-terminal-exec, which runs it
-- in the user's terminal (Settings, Default apps), not in a fixed one.
return {
    apps = {
        terminal = { "foot", "kitty -1", "alacritty", "wezterm", "konsole", "kgx", "uxterm", "xterm" },
        fileManager = { "nemo", "nautilus", "dolphin", "thunar",
            { command = "xdg-terminal-exec yazi", requires = { "xdg-terminal-exec", "yazi" } } },
        browser = { "zen-browser", "firefox", "chromium", "librewolf", "brave", "google-chrome-stable",
            "microsoft-edge-stable", "opera" },
        codeEditor = { "code", "codium", "zed", "zedit", "zeditor", "kate", "gnome-text-editor", "emacs",
            { command = "xdg-terminal-exec nvim", requires = { "xdg-terminal-exec", "nvim" } },
            { command = "xdg-terminal-exec micro", requires = { "xdg-terminal-exec", "micro" } },
            "windsurf", "antigravity", "cursor" },
        officeSoftware = { "libreoffice", "onlyoffice-desktopeditors", "wps" },
        textEditor = { "gnome-text-editor", "kate", "emacs" },
        volumeMixer = { "pavucontrol-qt", "pavucontrol" },
        taskManager = { "gnome-system-monitor", "plasma-systemmonitor --page-name Processes",
            { command = "xdg-terminal-exec btop", requires = { "xdg-terminal-exec", "btop" } } },
        imageViewer = { "loupe", "eog", "gthumb", "swayimg", "imv" },
        mediaPlayer = { "showtime", "celluloid", "mpv", "vlc", "haruna" },
        audioPlayer = { "amberol", "rhythmbox", "lollypop", "elisa", "strawberry", "audacious", "vlc" },
        documentViewer = { "xreader", "papers", "evince", "okular", "zathura" },
        archiveManager = { "file-roller", "engrampa", "xarchiver", "ark" },
    },
    -- Workspaces per group: SUPER + 1..0 reach workspaces 1-10, 11-20, ... of the current group.
    workspace_group_size = 10,
}
