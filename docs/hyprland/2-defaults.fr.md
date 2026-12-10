---
title: Valeurs par défaut de la configuration de Hyprland
description: Les raccourcis, règles de fenêtres, animations, gestes, écrans, apps et services de session qu'apporte la configuration Hyprland de Hyprnux.
audience: user
---

# Valeurs par défaut de la configuration de Hyprland

Ce que la configuration règle pour vous. Réglages en change l'essentiel ; [Personnaliser la configuration de Hyprland](../customize-hyprland.md) couvre le reste.

## Raccourcis

Plus de soixante raccourcis, par groupes : fenêtres, espaces de travail, écrans, captures, session, apps, médias et utilitaires. Quelques-uns pour commencer :

| Touches | Ce qu'il fait |
|---|---|
| `Super` + `Entrée` | Ouvrir le terminal (aussi `Super` + `T` et `Ctrl` + `Alt` + `T`) |
| `Super` + `E` | Ouvrir le gestionnaire de fichiers |
| `Super` + `Q` | Fermer la fenêtre |
| `Super` + la touche à gauche de `1` | Faire descendre l'espace Terminal depuis le haut |

`Super` est la touche avec le logo Windows (la touche Commande d'un clavier Mac). **Réglages, Système, Clavier, Raccourcis** les liste tous et les change : voir [Changer les raccourcis clavier](https://docs.hyprnux.org/fr/settings-app/shortcuts/). [Utiliser le bureau](https://docs.hyprnux.org/fr/guides/user-guide/) montre les raccourcis du shell.

## Apps

Huit rôles, chacun tenu par la première app trouvée sur l'ordinateur : terminal, gestionnaire de fichiers, navigateur, éditeur de code, suite bureautique, éditeur de texte, mixeur de volume et gestionnaire de tâches. Le terminal est foot, puis kitty, Alacritty et d'autres ; le gestionnaire de fichiers est Nemo, puis Nautilus, Dolphin et d'autres. **Réglages, Système, Applications par défaut** les change : voir [Choisir vos applications par défaut](https://docs.hyprnux.org/fr/settings-app/default-apps/).

## Espaces spéciaux

Un nouveau compte en reçoit un, Terminal : un espace qui descend du haut par-dessus les autres et lance foot. **Réglages, Personnalisation, Espaces de travail** en ajoute d'autres ou le retire : voir [Régler vos espaces de travail](https://docs.hyprnux.org/fr/settings-app/workspaces/).

## Règles de fenêtres

Des règles donnent à certaines fenêtres leur place et leur taille : les dialogues de fichiers flottent au milieu de l'écran, et les fenêtres d'image dans l'image flottent, gardent leur forme et vous suivent sur chaque espace de travail. Chaque règle a un nom qui commence par `hyprnux:`, si bien que votre propre fichier peut en désactiver une sans la recopier.

## Animations

Les fenêtres, les panneaux et les espaces de travail bougent sur des ressorts : un mouvement changé en route garde sa vitesse au lieu de repartir de zéro. Les fondus et les fenêtres qui se ferment suivent des courbes simples. Réglages et votre propre fichier les changent.

## Gestes du pavé tactile

| Doigts | Geste | Ce qu'il fait |
|---|---|---|
| 3 | Glisser dans n'importe quel sens | Déplacer la fenêtre |
| 3 | Pincer | Mettre la fenêtre en plein écran |
| 4 | Glisser à gauche ou à droite | Changer d'espace de travail |
| 4 | Glisser vers le haut | Ouvrir le lanceur |

**Réglages, Système, Souris et pavé tactile, Gestes** les change.

## Écrans

Chaque écran reçoit son mode préféré et une échelle choisie selon sa taille et sa résolution, pour qu'un écran 4K ne soit pas minuscule. Un écran qui n'annonce aucune taille physique, comme un projecteur, reçoit l'échelle 1. **Réglages, Système, Écrans** règle chaque écran : voir [Régler vos écrans](https://docs.hyprnux.org/fr/settings-app/displays/).

## Clavier

La disposition de clavier choisie à l'installation, US sinon. **Réglages, Système, Clavier, Disposition** la change : voir [Langue, région et disposition du clavier](https://docs.hyprnux.org/fr/settings-app/language-and-region/).

## Services de session

Hyprland démarre la session Hyprnux, qui démarre cinq services : le service d'inactivité (le verrouillage automatique et l'extinction de l'écran), l'historique du presse-papiers, un veilleur pour les images copiées, l'agent de localisation, et un veilleur qui donne tout de suite ses réglages à une souris ou un pavé tactile branché plus tard. [Désactiver un service de session](../customize-hyprland.md#désactiver-un-service-de-session) montre comment en arrêter un.
