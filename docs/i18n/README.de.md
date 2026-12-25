<div align="center">

<img src="../../Dusty/Dusty/Assets.xcassets/AppIcon.appiconset/icon_256.png" width="96" height="96" alt="">

# Dusty

**Ein Mac-Cleaner, der dir sagt, wie viel Platz du wirklich zurückbekommst.**

Kostenlos und Open Source. Er sitzt in deiner Menüleiste.

[English](../../README.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · **Deutsch** · [Español](README.es.md) · [Français](README.fr.md) · [Русский](README.ru.md)

<br>

<img src="../screenshots/demo.gif?v=5" width="480" alt="Dusty">

</div>

## Auf einen Blick

- **Echte Zahlen.** Auf dem Mac teilen sich viele Dateien ihren Speicher. Dusty zählt, was die Festplatte zurückbekommt, nicht, wie groß ein Ordner aussieht.
- **Sag, wie viel du brauchst.** „50 GB freimachen“, und Dusty wählt, was du am wenigsten vermisst, zeigt es dir und hört bei 50 auf.
- **Was benutzt wird, bleibt,** egal von welchem Programm, nicht nur von einer Liste bekannter Apps.
- **Es sagt, was danach passiert.** Kommt von selbst wieder, wird neu geladen, wird neu gebaut oder kommt nicht wieder.
- **30 Sekunden zum Umentscheiden.** Ein Klick bringt alles zurück an seinen Platz.
- **Es kommt nur an Müll heran.** Gelöscht wird aus einer festen, lesbaren Liste von Ordnern. Dokumente, Fotos und Mails sind außer Reichweite.
- **Es kostet nichts.** MIT-Lizenz, kein Konto, keine Telemetrie.

## Installation

```bash
brew install --cask yagcioglutoprak/tap/dusty
```

Oder lade `Dusty.dmg` aus dem [neuesten Release](https://github.com/yagcioglutoprak/dusty/releases/latest). Signiert und von Apple notarisiert. Dusty braucht macOS 13 oder neuer und aktualisiert sich selbst.

## Warum die Zahlen anders sind

Auf dem Mac des Entwicklers sieht der Store von `pnpm` nach 8,2 GB aus. Löschen bringt 0,3 GB, weil die Projekte dieselben Blöcke nutzen. Der Cache von `uv` sieht nach 26 GB aus und bringt 7,8 GB. Dusty fragt APFS, welche Blöcke sonst niemand nutzt, und zählt keinen Ordner doppelt.

## Was es aufräumt

| Liste | Inhalt | Nach dem Aufräumen |
| --- | --- | --- |
| **Sicher zu löschen** | Caches von Apps und Browsern, Apps auf Chromium-Basis (Slack, Discord, VS Code …) und Protokolle | Deine Apps legen es von selbst neu an |
| **Entwicklerdateien** | Xcode, npm, Yarn, pnpm, pip, uv, Cargo, Go, Homebrew, Gradle, CocoaPods, Test-Browser, JetBrains, Android Studio und mehr | Wird bei Bedarf neu geladen oder gebaut |
| **Du entscheidest** | Papierkorb, alte Installer, Simulatoren, Xcode-Archive, KI-Modelle, Time-Machine-Schnappschüsse und Build-Ordner alter Projekte | Nichts ist vorab markiert |

## Terminal

```bash
dusty scan              # zeigt, was weg kann
dusty free 20GB         # Plan für 20 GB, löscht nichts
dusty free 20GB --yes   # ausführen
```

Mehr Details, Sicherheitsregeln und FAQ: [englisches README](../../README.md).
