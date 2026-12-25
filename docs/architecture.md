# Architecture Overview

Dusty is split into two layers: a thin menu bar app and a UI-free cleaning
engine. The boundary keeps deletion rules testable without SwiftUI.

```text
                 +-----------------------------+
                 | Dusty menu bar app          |
                 | SwiftUI, MenuBarExtra,      |
                 | settings, panels, alerts    |
                 +--------------+--------------+
                                |
                                | asks for scans and cleans
                                v
                 +-----------------------------+
                 | CleanerEngine               |
                 | find, measure, plan, delete,|
                 | undo, log                   |
                 +--------------+--------------+
                                |
                                | every delete must pass through
                                v
                 +-----------------------------+
                 | SafetyValidator             |
                 | allowlist, protected paths, |
                 | owner, link, volume checks  |
                 +-----------------------------+
```

## Layer Responsibilities

`Dusty/` contains the macOS app. It owns the menu bar surface, settings,
notifications, confirmation sheets, and view models. It should stay a thin
presentation layer over the engine.

`CleanerEngine/` contains the Swift package used by both the app and CLI. It
owns cleanup targets, scanning, size calculation, deletion plans, undo support,
and deletion logs. It has no SwiftUI dependency and is covered by unit tests.

`SafetyValidator` is the authorization point for deletion. It rejects paths
outside registered targets, protected user folders, symlink escapes, and
non-boot-volume paths before an item can be removed or restored.

The intended dependency direction is:

```text
Dusty app -> CleanerEngine -> SafetyValidator
```

No UI code should bypass the engine, and no delete path should bypass
`SafetyValidator`.

## A scan, step by step

```text
CleanupTargetRegistry   what Dusty may touch, as data
        |
TargetCollector         lists the items of each target: no folder in two targets,
        |               nothing SafetyValidator would refuse
        |  UsageSnapshot   which files running programs have open
        v
TreeMeasurer            sizes all items on one pool of threads (getattrlistbulk),
        |               counting clones and hard links as what comes back
        v
RoomPlanner             picks items for "free up 50 GB", least regretted first
```

## A clean, step by step

`CleanerEngine.delete` takes the items and, for each one: asks `UsageSnapshot` again,
asks `SafetyValidator`, then moves the item to `HoldingArea`
(`~/Library/Application Support/Dusty/Undo`). That is one rename, however large the item
is. `restore` moves it back through the same checks, `purge` deletes it after 30 seconds,
and `purgeLeftovers` finishes at the next launch what an early quit left behind. Items
that can never be made again go to the Trash instead, and Dusty never deletes from there
except when you clean the Trash itself.

## Memory

The memory feature sits beside the cleaning pipeline and never touches a file,
so it has no path through `SafetyValidator`. It is split the same way:

```text
CleanerEngine                                  Dusty app
  MemoryMonitor         kernel VM counters,      MemoryModel     samples, tracks which app
                        swap, pressure level                     was used when, quits and
  ProcessMemoryScanner  per-process footprint,                   reopens apps (after the
                        responsible process                      user confirms)
  AppMemoryGrouping     processes -> apps (pure) MemoryView      card, screen, sheet, receipt
  MemoryAdvisor         idle suggestions,
                        growth, alert policy (pure)
```

Everything that decides (grouping, suggestions, growth, when to alert) is pure
and unit tested. The only action, quitting an app, lives in the app layer and
uses `NSRunningApplication.terminate()`, the same request ⌘Q sends: apps can
save, ask, or refuse. Nothing is force quit, no signal is sent to any process,
and nothing runs as root. `dusty memory` and the Shortcuts action only read.
