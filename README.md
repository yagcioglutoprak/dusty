<div align="center">

<img src="Dusty/Dusty/Assets.xcassets/AppIcon.appiconset/icon_256.png" width="96" height="96" alt="">

# Dusty

**A Mac cleaner that tells you how much space you really get back.**

Free and open source. It lives in your menu bar.

[![Release](https://img.shields.io/github/v/release/yagcioglutoprak/dusty?color=17150F&label=Release)](https://github.com/yagcioglutoprak/dusty/releases/latest)
[![CI](https://github.com/yagcioglutoprak/dusty/actions/workflows/ci.yml/badge.svg)](https://github.com/yagcioglutoprak/dusty/actions/workflows/ci.yml)
[![macOS 13+](https://img.shields.io/badge/macOS-13%2B-17150F?logo=apple)](https://www.apple.com/macos/)
[![License: MIT](https://img.shields.io/github/license/yagcioglutoprak/dusty?color=17150F)](LICENSE)
[![Stars](https://img.shields.io/github/stars/yagcioglutoprak/dusty?label=Stars&color=F3CF3A)](https://github.com/yagcioglutoprak/dusty/stargazers)

**English** · [简体中文](docs/i18n/README.zh-CN.md) · [日本語](docs/i18n/README.ja.md) · [Deutsch](docs/i18n/README.de.md) · [Español](docs/i18n/README.es.md) · [Français](docs/i18n/README.fr.md) · [Русский](docs/i18n/README.ru.md)

[**Download**](https://github.com/yagcioglutoprak/dusty/releases/latest) ·
[Install](#install) ·
[Why the numbers differ](#why-the-numbers-differ) ·
[What it cleans](#what-it-cleans) ·
[Why it is safe](#why-you-can-trust-it) ·
[Command line](#command-line-and-shortcuts) ·
[FAQ](#faq)

<br>

<img src="docs/screenshots/demo.gif?v=5" width="480" alt="Dusty scans the disk and grains of dust pile up on the disk bar. A click on Clean lists what goes, the grains blow away, and an Undo button counts down. Then a plan to free up 50 GB.">

</div>

## At a glance

- **Real numbers.** Files on a Mac often share storage. Dusty counts what the
  disk gets back, not what a folder looks like.
- **Tell it how much you need.** "Free up 50 GB" and Dusty picks what you will
  miss least, shows it to you, and stops at 50.
- **It leaves files alone while they are in use.** By any program, not only by
  the apps on a list.
- **It says what happens afterwards.** Every item is marked: comes back by
  itself, downloads again, builds again, or does not come back.
- **30 seconds to change your mind.** One click puts everything back where it was.
- **It can only touch junk.** Deletes come from a fixed, readable list of
  folders. Your documents, photos and mail are out of reach by design.
- **It costs nothing.** MIT licensed, no account, no telemetry. The panel speaks
  English, French, German, Russian and Spanish.

## Install

```bash
brew install --cask yagcioglutoprak/tap/dusty
```

Or download `Dusty.dmg` from the
[latest release](https://github.com/yagcioglutoprak/dusty/releases/latest),
drag it to Applications, and open it. Both are signed and notarized by Apple.

Dusty shows up in your menu bar as a disk icon with your free space next to it.
It needs macOS 13 Ventura or later, and it keeps itself up to date (you can turn
that off in Settings).

## Why the numbers differ

On this developer's Mac, `pnpm`'s package store looks like 8.2 GB. Deleting it
gives back 0.3 GB, because the projects that installed those packages share the
same blocks on disk. `uv`'s cache looks like 26 GB and gives back 7.8 GB.

A cleaner that adds up file sizes promises space it cannot deliver. Dusty asks
APFS the right question:

- **Clones.** When two files share their blocks, only the blocks nobody else uses
  count.
- **Hard links.** A file with a second name somewhere else counts for nothing. If
  both names are inside the folder, it counts once.
- **No folder twice.** Homebrew's downloads sit inside the app cache folder. They
  belong to Homebrew and are not counted again as an app cache.

Dusty measures 930,000 files in about 11 seconds on an M5 MacBook Pro.

## How it works

1. **Scan.** The disk becomes one bar: solid for your files, loose grains for what
   can go, empty for free space. Scanning never deletes.
2. **Clean.** The yellow button takes only what your apps make again on their own.
   It lists every item first.
3. **Or make room.** Say how much you need. Dusty takes things in the order you
   would miss them least: caches that refill by themselves, then downloads you have
   not used for months, then recent ones. It never picks something that cannot come
   back, except trash you threw away more than 30 days ago.
4. **Undo.** For 30 seconds, ⌘Z puts everything back. After that the space is free.

<p align="center">
<img src="docs/screenshots/overview.png" alt="Four Dusty screens: the disk bar with a Clean button, a plan to free up 50 GB, the list of developer files, and the confirmation that lists what goes">
</p>

## What it cleans

58 kinds of things in three lists. Tap one in the app and it tells you what it is.

| List | What is in it | After a clean |
| --- | --- | --- |
| **Safe to clean** | App caches, browser caches (Safari, Chrome, Firefox, Edge, Brave, Arc, Vivaldi), caches of every desktop app built on Chromium (Slack, Discord, VS Code and so on), app logs | Your apps make it again on their own |
| **Developer files** | Xcode DerivedData, SwiftUI previews and old device files. npm, Yarn, pnpm, pip, uv, Bun, Deno, Cargo, Go, Homebrew, Composer, Gradle, Maven, CocoaPods, SwiftPM, Dart and Flutter. Playwright, Puppeteer and Cypress browsers. Android Studio, JetBrains, Unity, Kotlin/Native, ccache, Lima. Docker, only if you tick it | Downloaded or built again when you need it |
| **You decide** | Trash, old installers in Downloads, simulators, Xcode archives, iPhone software updates, AI models (Ollama, Hugging Face, LM Studio, llama.cpp), Time Machine snapshots, crash reports, and build folders of old projects | Nothing here is ticked for you |

**Old projects.** Dusty finds the `node_modules`, Cargo `target` or virtual
environment of projects nobody touched for 30 days, in monorepos too. The rules are
strict on purpose. The tool's own file has to sit right next to the folder, so a
folder you happened to call `target` is never offered. One recent edit anywhere in
the project, at any depth, and the project is left alone.

**In use.** Before every clean Dusty looks at which files are open, by any program
you started. A command line tool running straight out of the `npx` or `uv` cache
keeps its own folder, and the rest of the cache can still go.

**Worth knowing.** Dusty points out what a person would spot: data left behind by an
app you removed, a cache nothing has written to since spring, one that is full again
five days after every clean, a disk that will be full in three weeks.

## Memory

Memory sits on the home screen right under the disk: what is in use, the
pressure, and, when idle apps are sitting on memory, a **Free up** button that
gets it back in one tap (after a confirmation). Open the card for the full
picture.

<p align="center">
<img src="docs/screenshots/memory.png" width="420" alt="Dusty's Memory screen: 12 GB used of 16 GB with elevated pressure, the memory split into apps, system, compressed, and cached files, a last-hour graph, 2.35 GB held by idle apps with a Free up button, and the apps list with Xcode in use, a growing Chrome with a Relaunch button, and Photos ticked">
</p>

- **The real picture.** Memory in use, split the way Activity Monitor splits it
  (apps, system, compressed, cached files), swap, the last hour at a glance, and
  memory pressure: the signal that actually says whether your Mac needs more.
- **Apps, not processes.** Every app's total counts all the processes working for
  it: Chrome's helpers, Safari's web pages, the tools a terminal started. That is
  the memory you get back by quitting it.
- **Idle apps, already ticked.** Big apps you have not used for an hour (or the
  wait you set) are suggested. Dusty knows because it notices when you switch apps.
  Terminals, virtual machines, calls, and anything playing or recording sound are
  never suggested.
- **Free up, with a way back.** One tap quits the suggested apps after a
  confirmation that lists every app and its memory. Apps quit the way ⌘Q quits
  them, so anything with unsaved work asks first. For a few seconds afterwards,
  **Reopen** (or ⌘Z) brings them all back.
- **Leaks, caught.** An app that keeps growing (a browser open all week, a leaky
  Electron app) is flagged with how much it grew, and a **Relaunch** button gives
  that memory back without losing your place.
- **A heads-up when it matters.** If memory pressure stays high, a notification
  names the apps holding the most. Optionally, the menu bar shows `RAM 72%`.

**What Dusty will not do:** force quit, kill processes, or run `purge`. Purging
needs root, and it only evicts the file cache that macOS already hands to any
app the moment it asks, so your Mac just reads those files from disk again. A
Mac with little free memory and normal pressure is using its RAM well.

## Hands-off mode

- **Background scan** (on by default, every 4 hours) keeps the "N GB to clean"
  figure in the menu bar current. It never deletes anything.
- **Auto clean** (off by default) runs on a schedule (daily, weekly, or every
  two weeks), or the moment free space drops below a threshold you pick. You
  choose the scope: only what is safe to clean, or developer files too.

Unattended cleans follow the same rules as the panel, with two differences: they
never touch the Trash, and there is no undo, because nobody is there to press it.
What is in use is skipped, a notification reports what was freed, and every path
lands in the deletion log. They stand down on Low Power Mode and never run while dry
run is your default.

## Why you can trust it

"Mac cleaner" usually means "app that deletes things you cannot see." Dusty is
built the other way around. The deletion logic is a separate, fully tested
Swift package (`CleanerEngine`) with no UI, and a single component,
`SafetyValidator`, is the only thing that can authorize a delete. It enforces:

- **Allowlist only.** A path is deletable only if it descends from an explicit
  target in [`CleanupTargetRegistry`](CleanerEngine/Sources/CleanerEngine/CleanupTargetRegistry.swift).
  There is no "delete everything except" logic anywhere in the codebase.
- **Protected folders are off limits.** Documents, Desktop, Pictures, the Photos
  library, Music, Movies, Mail, iCloud Drive, Keychains, and Application Support
  are rejected even as prefixes. The only Application Support exceptions are the
  specific cache subfolders named by registered targets, never an app's whole
  folder.
- **No symlink escapes.** Symlinks are never followed, including a symlinked
  parent folder. The path is resolved and checked again against the allowlist.
- **Boot volume only, no root.** Dusty never runs as root or uses `sudo`, and
  nothing SIP-protected is touched. The only paths outside your home folder are
  the crash reports under `/Library/Logs`.
- **Nothing in use.** Right before a delete Dusty asks the system which files are
  open, and skips those. An app that started after the scan is respected too.
- **No surprises inside.** A folder is refused when it holds something that belongs to
  another item on the list, or a mounted disk image.
- **Undo.** Cleaned items wait in Dusty's own folder for 30 seconds. Restores are
  checked the same way deletes are, so an item can only go back to a place its
  target is allowed to touch. What cannot be made again, like an old installer, goes
  to the Trash instead and stays there until you empty it.
- **Dry run.** One switch makes every clean report what it would delete, and
  delete nothing.
- **Memory is quit, never killed.** Freeing memory asks each app to quit the way
  ⌘Q does, only after you confirm the list. Nothing is force quit, no process is
  signalled, and no file is touched.
- **A written record.** Every action (time, path, bytes) is appended to
  `~/Library/Application Support/Dusty/deletion-log.jsonl`.

If a permission error hits one file, that file is skipped and the rest carries
on. The longer design writeup, with code, is
[How Dusty is built to avoid deleting the wrong thing](https://toprak.sh/dusty/safety/).

Found a way to make it delete something outside the allowlist? Please report it
privately: see [SECURITY.md](.github/SECURITY.md).

## How it compares

The honest version, set against the paid cleaners (CleanMyMac and the like):

| | Dusty | CleanMyMac and similar |
| --- | --- | --- |
| Price | Free, MIT licensed | Paid license or subscription |
| Source code | Open, every deletion rule is readable | Closed |
| What it can delete | A fixed allowlist, nothing outside it | Broad categories, not all of them visible |
| Sizes shown before deleting | Always, per path | Varies |
| Counts shared storage (clones, hard links) correctly | Yes | Varies |
| Undo and a written deletion log | Yes | Varies |
| CLI and Shortcuts automation | Yes | Rare |
| Freeing RAM | Quits the idle apps you confirm, with Reopen | Often `purge` as root |
| Account or telemetry | None | Often |

## Command line and Shortcuts

The same engine, allowlist, and safety rules, scriptable. The `dusty` CLI ships
inside the app, and the Homebrew cask puts it on your `PATH`:

```bash
dusty scan                       # what can go, and what you really get back
dusty free 20GB                  # plan how to free 20 GB, deletes nothing
dusty free 20GB --yes            # do it
dusty clean                      # print the plan for the safe list
dusty clean --level developer --trash --yes   # park developer caches in the Trash
dusty scan --json                # machine-readable
dusty targets                    # print everything Dusty is allowed to touch
dusty memory                     # memory in use, pressure, top apps (read-only)
```

Nothing is deleted without `--yes`. Installers, Xcode archives, simulators, Docker
and AI models stay a manual pick in the app, and what a running program uses is
skipped. Installed from the DMG instead of Homebrew? Link it once:

```bash
ln -s /Applications/Dusty.app/Contents/Helpers/dusty /usr/local/bin/dusty
```

Three Shortcuts actions, **Clean Up**, **Get Reclaimable Space**, and
**Get Memory Usage**, put Dusty in any macOS automation. `dusty memory` and
**Get Memory Usage** only read: nothing quits an app except the panel, after you
confirm.

## Keyboard shortcuts

| Keys | In the panel |
| --- | --- |
| ⌘R | Rescan |
| ⌘, | Settings |
| Esc | Back |
| ⌘Z | Undo the last clean, or reopen the apps a memory quit closed |
| ⌘Q | Quit |

## Settings

<details>
<summary>Everything you can change</summary>

- **General:** launch at login, and the panel language (English, French, German,
  Russian, Spanish, or match the system)
- **Menu bar:** show free space, a percentage, or just the icon; show or hide
  the "N GB to clean" suffix; show memory in use (`RAM 72%`); how often free
  space refreshes (default 30 s)
- **Automation:** background scan and how often (default every 4 hours);
  scheduled auto clean; auto clean when free space runs low, and the threshold;
  whether unattended cleans include developer files
- **Memory:** warn when memory pressure stays high (on by default); how long an
  app has to sit unused before it is suggested (default 1 hour)
- **Cleanup defaults:** dry run by default; move what cannot come back to the
  Trash instead of deleting it; the age at which crash reports are offered (default
  30 days)
- **Statistics:** space reclaimed all-time, number of cleans, recent cleans
- **Updates:** automatic checks, automatic install, and Check for Updates Now

</details>

## Full Disk Access

Dusty is not sandboxed, because a sandboxed app cannot reach the caches it is
meant to clean. Almost everything works out of the box. macOS hides the Trash,
Safari's cache and a few system folders until you turn on Full Disk Access:

1. Open **System Settings > Privacy & Security > Full Disk Access**
2. Add **Dusty**
3. Reopen the app

Without it, those few places are skipped and everything else works.

## FAQ

<details>
<summary><b>Is it actually free?</b></summary>

Yes. MIT licensed, no trial, no upsell, no account.
</details>

<details>
<summary><b>Can it delete my projects or documents?</b></summary>

No. Those folders are rejected by the validator before anything is touched, and
only the folders on Dusty's list are ever in scope. An old project only ever offers
its build folders, never your code.
</details>

<details>
<summary><b>What if I clean something I needed?</b></summary>

Press Undo (or ⌘Z) in the 30 seconds after a clean and the items go back where they
were. A few things are final, and Dusty says so before you confirm: emptying the
Trash, simulators, Docker data and Time Machine snapshots. Everything else comes back
or downloads again when something needs it, and the deletion log records every path.
</details>

<details>
<summary><b>How does it update?</b></summary>

With [Sparkle](https://sparkle-project.org): it checks once a day and installs
signed updates on its own. You can turn either off in **Settings > Updates**.
Homebrew installs update the same way.
</details>

<details>
<summary><b>Why not the Mac App Store?</b></summary>

The App Store requires sandboxing, and a sandboxed app cannot reach the caches
Dusty cleans. The trade off would defeat the point.
</details>

<details>
<summary><b>Can Dusty free up RAM?</b></summary>

Yes, the honest way. The Memory screen shows which apps hold your memory, ticks
the big ones you have not used in a while, and quits them after you confirm, the
way ⌘Q would (with a Reopen button for a few seconds). It does not run `purge`:
that needs root and only drops the file cache, which macOS already gives back
the moment an app needs it.
</details>

<details>
<summary><b>How is this different from <code>rm -rf ~/Library/Caches</code>?</b></summary>

It shows what each item is and what it really gives back, skips what is in use, keeps
your AI models and Python environments that live in there, gives you 30 seconds to
undo, and logs what it did.
</details>

<details>
<summary><b>Why does Dusty show less than other cleaners?</b></summary>

Because it counts what the disk gets back. Package managers and Xcode share storage
between files, so a folder of 26 GB can be worth 8. See
[Why the numbers differ](#why-the-numbers-differ).
</details>

## Contributing

Pull requests are welcome, especially new cleanup targets and
[translations](https://github.com/yagcioglutoprak/dusty/issues/33). See
[CONTRIBUTING.md](CONTRIBUTING.md), pick up a
[good first issue](https://github.com/yagcioglutoprak/dusty/labels/good%20first%20issue),
and share scan results or a missing cache in
[Discussions](https://github.com/yagcioglutoprak/dusty/discussions/5).

**Add a cleanup target.** Targets are data, not code. One entry in
`CleanupTargetRegistry.swift`, a name and one sentence in the translation files, and
the scanner, the panel and the safety checks all pick it up:

```swift
CleanupTarget(
    id: "deno-cache",
    displayName: "Deno Cache",
    level: .developer,
    pathTemplates: ["~/Library/Caches/deno"],
    category: "Package Manager",
    deletesContentsNotDirectory: true,
    comeback: .download
)
```

**How it is put together.**

```
CleanerEngine/    Swift package: scan, size, delete, safety, memory. No SwiftUI. Unit tested.
Dusty/            SwiftUI menu bar app (MenuBarExtra) on top of the engine.
```

Keeping the engine free of UI means the rules that matter are tested on their
own. It compiles in Swift 6 language mode with strict concurrency, and CI treats
warnings as errors. See [docs/architecture.md](docs/architecture.md) for the
one-screen map.

```bash
cd CleanerEngine && swift test
```

<details>
<summary><b>Build from source</b></summary>

This one line clones the repo, builds it on your Mac, and installs it to
`/Applications`. Because the build happens locally, macOS opens it with no
Gatekeeper prompt:

```bash
curl -fsSL https://raw.githubusercontent.com/yagcioglutoprak/dusty/main/scripts/install.sh | bash
```

It needs Xcode 16 or later (not just the Command Line Tools). By hand:

```bash
git clone https://github.com/yagcioglutoprak/dusty.git
cd dusty/Dusty
open Dusty.xcodeproj   # then run the Dusty scheme, or:
xcodebuild -scheme Dusty -configuration Release build
```

Maintainers: cutting a notarized release is in [docs/SIGNING.md](docs/SIGNING.md)
and auto-updates in [docs/UPDATES.md](docs/UPDATES.md).
</details>

## License

MIT. See [LICENSE](LICENSE).

---

<div align="center">
made by <a href="https://toprak.sh">toprak.sh</a>
</div>
