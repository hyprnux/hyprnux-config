---
title: Aperçu de la configuration de Hyprland
description: Ce qu'est la configuration Hyprland de Hyprnux, comment l'installer sur Arch Linux, et ce qu'elle laisse à vous et à votre propre fichier.
audience: user
---

# Aperçu de la configuration de Hyprland

Hyprland est le gestionnaire de fenêtres du bureau Hyprnux. La configuration de Hyprnux lui donne tout ce qu'il faut à un bureau, si bien qu'un nouveau compte fonctionne dès sa première connexion, sans rien régler : raccourcis, règles de fenêtres, animations, gestes du pavé tactile, écrans et services de la session.

La configuration est le paquet `hyprnux-hyprland`. Elle est écrite en Lua et demande Hyprland 0.56 ou plus récent et systemd 254 ou plus récent.

## L'installer

L'installation complète de Hyprnux l'inclut. Seule :

```bash
sudo pacman -S hyprnux-hyprland
```

Un compte sans son propre `~/.config/hypr/hyprland.lua` utilise la configuration tout de suite. Si vous avez déjà ce fichier, ajoutez-y une fois cette ligne :

```lua
require("/usr/share/hyprnux/hyprland/hyprland")
```

Puis déconnectez-vous, choisissez la session Hyprland sur votre écran de connexion et reconnectez-vous.

## Ce qu'elle vous laisse

- **Réglages d'abord.** Les écrans, les raccourcis, les apps par défaut, les gestes, la langue et les espaces spéciaux ont chacun une page dans Réglages, qui écrit ses propres fichiers. [Ce que change chaque page de Réglages](https://docs.hyprnux.org/fr/settings-app/settings-pages/) les liste.
- **Votre propre fichier pour le reste.** `~/.config/hypr/custom.lua` se charge en dernier, donc il l'emporte toujours, et une mise à jour ne le réécrit jamais. [Personnaliser la configuration de Hyprland](../customize-hyprland.md) montre comment ajouter un raccourci, en remplacer un ou désactiver une règle.
- **Le terminal.** Le terminal, le shell fish et l'invite viennent avec le paquet compagnon `hyprnux-configs` : voir [Le terminal et fish](https://docs.hyprnux.org/fr/guides/terminal-and-fish/).

## Ce qu'elle ne fait pas

- Elle ne remplace pas votre propre `hyprland.lua` : vous choisissez où va sa ligne.
- Elle ne dessine ni la barre, ni le lanceur, ni les panneaux. Ce sont le shell de Hyprnux, qui ajoute son propre fichier à la configuration.
- Elle ne floute pas. Les effets de verre viennent du greffon Hyprglass : voir [Effets de verre](https://docs.hyprnux.org/fr/settings-app/glass-effects/).

## La désinstaller

```bash
sudo pacman -R hyprnux-hyprland
```

Retirez d'abord la ligne `require` de votre propre `hyprland.lua`, si vous l'avez ajoutée.
