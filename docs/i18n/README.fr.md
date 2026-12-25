<div align="center">

<img src="../../Dusty/Dusty/Assets.xcassets/AppIcon.appiconset/icon_256.png" width="96" height="96" alt="">

# Dusty

**Un nettoyeur pour Mac qui vous dit combien de place vous récupérez vraiment.**

Gratuit et open source. Il vit dans votre barre des menus.

[English](../../README.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [Deutsch](README.de.md) · [Español](README.es.md) · **Français** · [Русский](README.ru.md)

<br>

<img src="../screenshots/demo.gif?v=5" width="480" alt="Dusty">

</div>

## En bref

- **De vrais chiffres.** Sur un Mac, beaucoup de fichiers partagent leur espace. Dusty compte ce que le disque récupère, pas ce que pèse un dossier en apparence.
- **Dites-lui combien il vous faut.** « Libérer 50 Go », et Dusty choisit ce qui vous manquera le moins, vous le montre et s'arrête à 50.
- **Il ne touche pas à ce qui est utilisé,** par n'importe quel programme, pas seulement par une liste d'apps.
- **Il dit ce qui se passe ensuite.** Chaque élément porte une note : revient tout seul, se retélécharge, se recompile ou ne revient pas.
- **30 secondes pour changer d'avis.** Un clic remet tout en place.
- **Il ne peut toucher qu'aux déchets.** Il supprime dans une liste fixe de dossiers que tout le monde peut lire. Documents, photos et e-mails sont hors de portée.
- **Il ne coûte rien.** Licence MIT, sans compte ni télémétrie.

## Installation

```bash
brew install --cask yagcioglutoprak/tap/dusty
```

Ou téléchargez `Dusty.dmg` depuis la [dernière version](https://github.com/yagcioglutoprak/dusty/releases/latest). Il est signé et notarisé par Apple. Il faut macOS 13 ou plus récent, et l'app se met à jour toute seule.

## Pourquoi les chiffres diffèrent

Sur le Mac du développeur, le store de `pnpm` semble peser 8,2 Go. Le supprimer rend 0,3 Go, car les projets utilisent les mêmes blocs du disque. Le cache de `uv` semble peser 26 Go et en rend 7,8. Dusty demande à APFS quels blocs personne d'autre n'utilise, et ne compte jamais un dossier deux fois.

## Ce qu'il nettoie

| Liste | Contenu | Après le nettoyage |
| --- | --- | --- |
| **Sans risque** | Caches des apps et des navigateurs, apps basées sur Chromium (Slack, Discord, VS Code…) et journaux | Vos apps les recréent toutes seules |
| **Fichiers de développement** | Xcode, npm, Yarn, pnpm, pip, uv, Cargo, Go, Homebrew, Gradle, CocoaPods, navigateurs de test, JetBrains, Android Studio et d'autres | Retéléchargé ou recompilé en cas de besoin |
| **À vous de choisir** | Corbeille, anciens installeurs, simulateurs, archives Xcode, modèles d'IA, instantanés Time Machine et dossiers de build d'anciens projets | Rien n'est coché d'avance |

## Terminal

```bash
dusty scan              # voir ce qui peut partir
dusty free 20GB         # plan pour libérer 20 Go, sans rien supprimer
dusty free 20GB --yes   # le faire
```

Plus de détails, règles de sécurité et FAQ : [README en anglais](../../README.md).
