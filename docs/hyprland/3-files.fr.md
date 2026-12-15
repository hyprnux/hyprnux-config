---
title: Fichiers de la configuration de Hyprland
description: Chaque fichier qu'installe la configuration Hyprland de Hyprnux, les fichiers qu'elle donne à un nouveau compte, et où vit chaque couche de la configuration.
audience: user
---

# Fichiers de la configuration de Hyprland

Où vit la configuration. Ne modifiez que vos propres fichiers : les autres appartiennent à un paquet ou à Réglages.

## Ce qu'installe le paquet

| Chemin | Quoi |
|---|---|
| `/usr/share/hyprnux/hyprland/` | La configuration elle-même : son fichier d'entrée `hyprland.lua`, les valeurs par défaut, et les scripts qu'elle appelle |
| `/etc/xdg/hypr/hyprland.lua` | L'entrée que Hyprland lit pour un compte sans `~/.config/hypr/hyprland.lua` : la seule ligne `require` |
| `/usr/share/hyprnux/shortcuts.d/hyprnux-configs.json` | La liste des raccourcis que lit Réglages, Raccourcis, avec leurs noms |
| `/usr/share/hyprnux/settings.d/hyprnux-configs/` | Les pages de Réglages de cette configuration : Raccourcis, Souris, Pavé tactile, Pointeur, Gestes et Écrans des espaces, avec leurs traductions |
| `/usr/lib/systemd/user/hyprnux-session.target` | La session que Hyprland démarre, et les services qu'elle lance |
| `/usr/share/libalpm/hooks/` | Une garde de pacman qui retient le rechargement automatique de Hyprland pendant qu'une mise à jour remplace ces fichiers |

## Ce qu'obtient un nouveau compte

Ces fichiers sont copiés une fois, à la création du compte. Un compte créé avant garde ce qu'il a.

| Chemin | Quoi |
|---|---|
| `~/.config/hypr/custom.lua` | Votre propre fichier, plein d'exemples en commentaire |
| `~/.config/hypr/hyprnux/special-workspaces.lua`, `shortcut-overrides.lua` | L'espace Terminal et son raccourci, tels que Réglages les écrit |
| `~/.config/hyprnux/special-workspaces.json`, `keybinds.json`, `shortcuts.d/` | Ce que Réglages garde pour ces deux pages |

## Les cinq couches

La configuration charge ses fichiers en cinq couches, et une couche plus tardive l'emporte sur une plus ancienne : les valeurs par défaut de Hyprnux, les autres paquets (`/usr/share/hyprnux/hyprland.d/`), cet ordinateur (`/etc/hyprnux/hyprland.d/`), les fichiers qu'écrivent les apps Hyprnux (`~/.config/hypr/hyprnux/`), et vous (`~/.config/hypr/custom.lua`). [Comment les couches se combinent](../customize-hyprland.md#comment-les-couches-se-combinent) donne le rôle de chacune.

Réglages et le shell réécrivent les fichiers de `~/.config/hypr/hyprnux/` : ne les modifiez pas. Vos changements vont dans `custom.lua`, ou dans `~/.config/hypr/custom/` quand vous [le scindez](../customize-hyprland.md#scinder-le-fichier).

## Les fichiers qu'écrivent les apps Hyprnux

Chaque fichier de `~/.config/hypr/hyprnux/` est généré à partir d'une source, et c'est la source que vous modifiez. La plupart des fichiers disent dans leurs premières lignes quelle page de Réglages les change.

| Fichier | Écrit par | Source de vérité | Comment Hyprland le prend |
|---|---|---|---|
| `settings.lua` | Réglages, Applications par défaut et Écrans des espaces | `~/.config/hyprnux/hyprland.json` : `apps.<role>` (un identifiant de bureau, ou `"auto"`) et `workspacePins` | Lu comme des données ; Réglages lance un rechargement après un changement |
| `input.lua` | Réglages, pages Souris, Pavé tactile et Pointeur | `~/.config/hyprnux/hyprland.json` : les clés `input.<setting>` | Lu comme des données ; un changement atteint la session aussitôt, et quelques-uns demandent un rechargement que Réglages lance |
| `gestures.lua` | Réglages, Gestes | `~/.config/hyprnux/hyprland.json` : les clés `gestures.*` (la liste des gestes et leurs options) | Lu comme des données ; Réglages fait reprendre le fichier à la session en cours après un changement |
| `window-modes.lua` | Réglages, Modes de fenêtres | Lui-même : la page modifie ce fichier | Lu comme des données ; Réglages lance un rechargement après un changement |
| `special-workspaces.lua` | Réglages, Espaces spéciaux | `~/.config/hyprnux/special-workspaces.json` | Lu comme des données ; Réglages lance un rechargement après un changement |
| `locale.lua` | Réglages, Langue et région | Les clés `i18n.accountLanguage` et `i18n.region` de `~/.config/hyprnux-shell/config.json` ; le fichier est supprimé quand le compte suit l'ordinateur | Lu comme des données ; Réglages recharge Hyprland après l'avoir écrit |
| `keybinds.lua` | Réglages, Raccourcis | `~/.config/hyprnux/keybinds.json`, avec les listes de raccourcis de `shortcuts.d/` | Chargé comme du code ; Hyprland le surveille et se recharge |
| `shortcut-overrides.lua` | Réglages, Raccourcis | `~/.config/hyprnux/keybinds.json` | Lu comme des données quand les raccourcis des valeurs par défaut sont créés |
| `display.lua` | Réglages, Écrans | Lui-même : la page modifie ce fichier | Chargé comme du code ; Hyprland le surveille et se recharge |
| `desktop.lua` | Le shell, par sa synchronisation du bureau | Les réglages d'apparence pour les polices du bureau, l'arrondi des fenêtres, le cadre des fenêtres (taille et couleurs de bordure, la bordure active dérivée de l'accent, écarts, ombre et flou), le curseur, le niveau de Rebond, la réduction des animations et les barres de titre GTK3 | Lu comme des données par le fichier Hyprland du shell (`50-hyprnux-shell.lua`, couche 2) |
| `glass.lua` | Le shell | Les clés `glass` de `appearance.json` | Chargé par le fichier Hyprland du shell (`50-hyprnux-shell.lua`, couche 2) |

Les couleurs de bordure viennent de `desktop.lua` (`general.col.active_border`, dérivée de l'accent, et `inactive_border`, chacune exactement `rgba(RRGGBBAA)`). `colors.lua`, avec les clés `active_border`, `inactive_border` et `background`, est une surcharge facultative que rien n'écrit par défaut : il est lu comme des données quand il est là et l'emporte sur `desktop.lua`, et votre `custom.lua` l'emporte sur les deux. Les clés `decoration.blur` de `desktop.lua` ne règlent que le flou des couches du shell, et seulement sans hyprglass (les valeurs par défaut coupent le flou dès que le plugin est chargé, et la règle `hyprnux:no-blur` le coupe pour les fenêtres) ; les clés `decoration.shadow` ne touchent que les fenêtres flottantes (règle `hyprnux:no-shadow-tiled`) ; `general.snap.window_gap` et `monitor_gap` gardent leurs valeurs par défaut et ne suivent pas `gaps_in` ni `gaps_out`.

Un thème de bureau actif peut définir le mode général et l'aperçu du défilement des modes de fenêtres dans un niveau inférieur, `~/.local/state/hyprnux/theme/window-modes.lua`. Votre choix l'emporte : une clé que vous réglez dans `window-modes.lua` est celle qui s'applique, et une clé que vous n'avez pas réglée suit le thème, et si votre propre fichier ne peut pas être chargé, l'erreur est signalée et le thème s'applique en entier. Hyprnux écrit ce fichier à partir du thème, ne le modifiez donc pas.

Un fichier lu comme des données est une table de valeurs simples : il ne peut pas appeler Hyprland. Un fichier dont la première ligne n'est pas la marque de l'app qui l'écrit n'est jamais remplacé : Réglages signale `settings.lua`, `input.lua`, `gestures.lua` et `special-workspaces.lua` comme modifiés à la main et attend que vous les supprimiez, et le shell laisse tranquille un `glass.lua` étranger. Supprimez un tel fichier et son app le réécrit à partir de sa source.

Ce que vous modifiez à la main, c'est la source, par Réglages, ou `custom.lua`, qui se charge après chacun de ces fichiers : une option que vous y réglez l'emporte sur eux. Vous ne modifiez jamais un fichier généré.

### Les fichiers des apps GTK et Qt

La synchronisation du bureau génère deux autres fichiers. Ce ne sont pas des fichiers de Hyprland : Hyprland ne les lit jamais, les apps GTK et Qt si. Le shell lance le générateur `hyprnux-desktop-sync` et écrit ce qu'il renvoie.

| Fichier | Écrit par | Source de vérité | Lu par |
|---|---|---|---|
| `~/.config/gtk-3.0/hyprnux.css`, `~/.config/gtk-4.0/hyprnux.css` | Le shell, par sa synchronisation du bureau | Le `appearance.json` effectif, le mode sombre ou clair et la palette du fond d'écran (`~/.local/state/hyprnux/palette.json`) | Les apps GTK, par le thème GTK de Hyprnux : la synchronisation ajoute une ligne `@import` au `gtk.css` du même dossier |
| `~/.local/state/hyprnux/qt-style.json` | Le shell, par sa synchronisation du bureau | La même, plus le mode résolu sous la clé `systemMode` | Les apps Qt, par le style Qt de Hyprnux, qui surveille le fichier et applique un changement aussitôt |

Un changement de l'apparence, du mode sombre ou clair ou de la palette du fond d'écran fait écrire de nouveau ces fichiers au shell, et la première ligne de chaque `hyprnux.css` dit que les modifications locales sont écrasées. Ce que vous modifiez à la main, c'est la source : l'apparence dans Réglages, qui écrit `~/.config/hyprnux/appearance.json`. L'interrupteur `colors` désactive les deux fichiers : `{"desktopSync": {"targets": {"colors": false}}}` dans `~/.config/hyprnux/desktop-sync.json`. Une clé écrite dans ce fichier l'emporte sur la même clé réglée dans Réglages. Sans le paquet `hyprnux-gtk-theme`, le shell n'écrit ni l'un ni l'autre, et sans style Qt de Hyprnux il laisse `qt-style.json` tranquille. La page [hyprnux-desktop-sync](https://github.com/hyprnux/hyprnux-toolkit/blob/main/hyprnux-desktop-sync/README.md) donne tout le contrat.

## Voir ce qui s'est chargé

```bash
hyprctl repl 'return hyprnux.report_text()'
```

La commande liste chaque fichier de la configuration et dit s'il s'est chargé.
