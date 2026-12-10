---
title: Comportement de la configuration de Hyprland
description: Ce que fait la configuration Hyprland de Hyprnux à la connexion, à un rechargement, à une mise à jour et sur un nouveau compte, et quand un fichier a une erreur.
audience: user
---

# Comportement de la configuration de Hyprland

## À la connexion

Hyprland lit la configuration, puis démarre la session Hyprnux. La session démarre ses services une fois, au démarrage de Hyprland, et les arrête quand Hyprland se ferme. Un rechargement ne les redémarre jamais.

## À un changement

Hyprland recharge sa configuration tout seul quand l'un de ses fichiers change. Réglages écrit ses fichiers, Hyprland recharge, et le changement se voit tout de suite. Un changement de `custom.lua` se voit dès que vous l'enregistrez.

## À une mise à jour

- Les fichiers du paquet changent d'un coup pour tous les comptes.
- Pendant que pacman les remplace, le rechargement automatique est retenu dans chaque session ouverte ; ensuite chaque session recharge une fois. Une configuration à moitié écrite n'est jamais chargée.
- `custom.lua` et les autres fichiers de votre compte ne sont jamais touchés.

## Sur un nouveau compte

Un nouveau compte reçoit ses fichiers de départ une fois (voir [Fichiers](3-files.md#ce-quobtient-un-nouveau-compte)). Un compte existant garde les siens : une version plus récente des fichiers de départ ne l'atteint pas.

## Quand un fichier a une erreur

Les autres fichiers se chargent quand même, et Hyprland montre l'erreur. [Quand un fichier a une erreur](../customize-hyprland.md#quand-un-fichier-a-une-erreur) dit ce qui s'applique encore et comment le voir. Si aucun raccourci n'a pu être créé, les raccourcis de secours de Hyprland prennent le relais.
