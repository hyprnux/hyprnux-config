---
title: Personnaliser la configuration de Hyprland
description: Ajoutez vos raccourcis et vos règles de fenêtres à la configuration de Hyprland, dans un fichier chargé en dernier que les mises à jour ne réécrivent pas.
audience: user
---

# Personnaliser la configuration de Hyprland

Hyprnux fournit une configuration complète de Hyprland, le gestionnaire de fenêtres. Vos changements vont dans un seul fichier, `~/.config/hypr/custom.lua`. Il est chargé en dernier : il l'emporte donc toujours, et une mise à jour ne le réécrit jamais.

La configuration est écrite en Lua, pour Hyprland 0.56 ou plus récent. Le fichier accepte tout appel que la configuration Lua de Hyprland accepte.

## Regardez d'abord dans Réglages

Réglages a une page pour chacun de ces éléments, et écrit ses propres fichiers : les écrans, les raccourcis, les apps par défaut, les couleurs, la langue et les espaces spéciaux. [Ce que change chaque page de Réglages](https://docs.hyprnux.org/fr/settings-app/settings-pages/) les liste toutes. Réservez `custom.lua` au reste.

## L'activer

Un compte sans `~/.config/hypr/hyprland.lua` utilise la configuration de Hyprnux sans rien faire. Si vous avez votre propre `hyprland.lua`, ajoutez-y cette ligne une fois :

```lua
require("/usr/share/hyprnux/hyprland/hyprland")
```

Placez la ligne là où vous voulez que la configuration de Hyprnux se charge : elle charge tout, `custom.lua` compris, à cet endroit. Pour une option, une ligne placée après l'emporte sur ce qui a été chargé, et une ligne placée avant perd.

Un nouveau compte reçoit un `~/.config/hypr/custom.lua` de départ, plein d'exemples en commentaire. Sur un compte plus ancien, créez le fichier vous-même.

## Comment les couches se combinent

La configuration se charge en cinq couches. Une couche plus tardive l'emporte sur une plus ancienne : pour une option, la dernière valeur définie gagne. Les raccourcis et les règles de fenêtres s'ajoutent.

| Couche | Emplacement | Contenu |
|--------|-------------|---------|
| 1. Valeurs par défaut | `/usr/share/hyprnux/hyprland/` | Les choix de Hyprnux : entrées, animations, règles de fenêtres et raccourcis |
| 2. Paquets | `/usr/share/hyprnux/hyprland.d/*.lua` | Les fichiers d'autres paquets : le shell (la barre et le lanceur), le greffon hyprglass, des tiers |
| 3. Cet ordinateur | `/etc/hyprnux/hyprland.d/*.lua` | La politique qu'un administrateur fixe pour l'ordinateur |
| 4. Apps Hyprnux | `~/.config/hypr/hyprnux/` | Les fichiers qu'écrivent Réglages, et le shell pour l'apparence du bureau |
| 5. Vous | `~/.config/hypr/custom.lua` | Le vôtre, chargé en dernier |

Comme `custom.lua` se charge après les fichiers qu'écrit Réglages, il l'emporte aussi sur eux.

Mettez vos changements dans la couche 5. Les apps Hyprnux réécrivent les fichiers de la couche 4 : ne les éditez pas.

## Ajouter un raccourci

```lua
hl.bind("SUPER + Y", hl.dsp.exec_cmd("my-command"), { description = "Utilities: My thing" })
```

La description place le raccourci dans un groupe, dans Réglages, Raccourcis et dans la liste des raccourcis, que [Utiliser le bureau](https://docs.hyprnux.org/fr/guides/user-guide/) montre comment ouvrir. Commencez-la par l'un de `Window`, `Workspace`, `Group`, `Monitor`, `Screen`, `Capture`, `Session`, `App`, `Media`, `Utilities` ou `Shell`, puis deux-points et un libellé.

Un raccourci sur des touches qu'une valeur par défaut utilise déjà s'ajoute à elle au lieu de la remplacer. Libérez d'abord l'ancien, comme le montre [Remplacer un raccourci de Hyprnux](#remplacer-un-raccourci-de-hyprnux).

Liez les chiffres et la ponctuation par code de touche. `SUPER + code:10` est la touche `1`. Une touche nommée comme `SUPER + 1` ne se déclenche jamais sur une disposition où cette touche demande `Maj`, comme l'AZERTY. Les lettres et les touches nommées comme `Return` ou `F1` gardent leur nom. Pour connaître le code d'une touche, lancez `xkbcli interactive-wayland` et appuyez dessus.

## Remplacer un raccourci de Hyprnux

Pour changer ou effacer un raccourci sans fichier, utilisez **Raccourcis** dans Réglages (voir [Changer les raccourcis clavier](https://docs.hyprnux.org/fr/settings-app/shortcuts/)). Dans `custom.lua`, libérez d'abord la combinaison, avec le texte exact qui l'a liée, modificateurs compris. Liez ensuite la vôtre :

```lua
hl.unbind("SUPER + X")
hl.bind("SUPER + X", hl.dsp.exec_cmd("my-command"), { description = "Utilities: My thing" })
```

`Super` + `X` ouvre par défaut l'éditeur de texte.

## Désactiver une règle de fenêtre

Chaque règle de fenêtre de Hyprnux a un nom qui commence par `hyprnux:`. Une couche plus tardive en désactive une par son nom, sans la recopier :

```lua
hyprnux.lib.rules.disable("hyprnux:policy:pip")
```

`hyprnux:policy:pip` est ce que reçoivent les fenêtres d'image dans l'image. Pour lister tous les noms :

```bash
hyprctl repl 'return table.concat(hyprnux.lib.rules.names(), "\n")'
```

## Scinder le fichier

Quand le fichier grossit, scindez-le. `require("custom.foo")` charge `~/.config/hypr/custom/foo.lua` exactement comme `custom.lua`.

## Quand un fichier a une erreur

Un fichier qui contient une erreur est signalé, et les autres fichiers se chargent quand même. Si l'erreur survient pendant l'exécution du fichier, ce qui la précède reste appliqué et le reste du fichier est ignoré. Une erreur de syntaxe ignore tout le fichier. L'erreur apparaît dans la bannière d'erreurs de Hyprland et dans `hyprctl configerrors`. Pour voir chaque fichier de la configuration et s'il s'est chargé :

```bash
hyprctl repl 'return hyprnux.report_text()'
```

Si aucun raccourci n'a pu être créé, les raccourcis de secours de Hyprland prennent le relais.

## Désactiver un service de session

Hyprland démarre la session Hyprnux, et la session démarre cinq services : le service d'inactivité, l'historique du presse-papiers, un second guetteur pour les images copiées, l'agent de localisation et un guetteur qui donne tout de suite ses réglages à une souris ou un pavé tactile branché plus tard. Pour en désactiver un, masquez-le :

```bash
systemctl --user mask cliphist.service
```

Les unités sont `hypridle.service`, `cliphist.service`, `hyprnux-cliphist-image.service`, `hyprnux-geoclue-agent.service` et `hyprnux-input-watch.service`. `systemctl --user unmask` en remet une. Masquer `hyprnux-input-watch.service` laisse un appareil branché plus tard avec les réglages par défaut de Hyprland jusqu'au prochain rechargement. Masquer `hypridle.service` désactive aussi le verrouillage automatique et l'extinction de l'écran à l'inactivité.

## Permissions de Hyprland

Hyprnux n’active jamais `ecosystem:enforce_permissions`. Si vous l’activez, la règle `cursorpos` porte sur `/usr/bin/hyprnux-pet`, le programme qui lit le pointeur pour l’animal de bureau.

## Aller plus loin

- [Utiliser Réglages](https://docs.hyprnux.org/fr/settings-app/using-settings/) : la recherche, les réglages avancés et la demande de mot de passe.
- [Ce que change chaque page de Réglages](https://docs.hyprnux.org/fr/settings-app/settings-pages/) : chaque page, par catégorie.
- [Utiliser le bureau](https://docs.hyprnux.org/fr/guides/user-guide/) : la barre, le lanceur et les raccourcis.
- [Installer sur un Arch Linux existant](https://docs.hyprnux.org/fr/guides/install/) : installer la configuration de Hyprland à la main.
