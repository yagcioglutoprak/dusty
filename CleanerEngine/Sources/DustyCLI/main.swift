import Foundation
import AppKit
import CleanerEngine

// The dusty CLI: the same engine, allowlist, and safety rules as the menu bar app,
// scriptable from a terminal. Nothing is deleted without --yes, and items the app
// requires a manual pick for (installers, archives, simulators, Docker, models)
// are never touched from here.

let cliVersion = "3.0.0"

// MARK: - Output helpers

func formatBytes(_ bytes: Int64) -> String {
    DiskSpaceMonitor.formatBytes(bytes)
}

func errPrint(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

func emitJSON<T: Encodable>(_ value: T) {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    if let data = try? encoder.encode(value), let text = String(data: data, encoding: .utf8) {
        print(text)
    }
}

func levelName(_ level: CleanupLevel) -> String {
    switch level {
    case .safe: return "safe"
    case .developer: return "developer"
    case .deep: return "deep"
    }
}

let usage = """
dusty \(cliVersion) - macOS disk cleaner (allowlist-only, shows every path)

USAGE
  dusty scan    [--level safe|developer|deep|all] [--json]
  dusty clean   [--level safe|developer|deep] [--dry-run] [--trash] [--yes] [--json]
  dusty free    <amount> [--dry-run] [--trash] [--yes] [--json]
  dusty targets [--json]
  dusty memory  [--top N] [--json]
  dusty version

COMMANDS
  scan      Measure reclaimable space (default: all levels). Deletes nothing.
  clean     Delete the ticked items at one level (default: safe).
            Prints the plan and exits unless --yes is given.
  free      Make room: "dusty free 20GB" picks what you will miss least, starting
            with what apps fill again on their own, and stops at 20 GB.
            Prints the plan and exits unless --yes is given.
  targets   List every cleanup target in the allowlist.
  memory    Show memory use, pressure, and the apps holding the most (default
            top 10, helpers counted with their app). Read-only: quits nothing.

OPTIONS
  --level, -l    Cleanup level: safe (1), developer (2), deep (3), or all (scan only)
  --dry-run, -n  Log what a clean would delete without deleting anything
  --trash, -t    Move items to the Trash instead of deleting them
  --yes, -y      Actually delete. Without it, clean only prints the plan.
  --top N        memory: how many apps to list
  --json         Machine-readable output

Sizes are what the disk gets back, not what a folder looks like: storage shared
with files that stay is not counted.
Items that need a manual pick in the app (installers, Xcode archives, simulators,
Docker, AI models) are never cleaned from here. Files a running program has open
are skipped.
"""

// MARK: - JSON shapes

struct TargetJSON: Encodable {
    let id: String
    let name: String
    let category: String
    let bytes: Int64
    let onDiskBytes: Int64
    let items: Int
    let autoSelected: Bool
    /// Programs that keep part of this target busy.
    let inUseBy: [String]
}

struct LevelJSON: Encodable {
    let level: Int
    let name: String
    let totalBytes: Int64
    let targets: [TargetJSON]
}

struct ScanJSON: Encodable {
    let scannedAt: Date
    let totalBytes: Int64
    let levels: [LevelJSON]
}

struct SkippedJSON: Encodable {
    let path: String
    let reason: String
}

struct CleanJSON: Encodable {
    /// The level cleaned, or nil for `dusty free`.
    let level: String?
    let dryRun: Bool
    let movedToTrash: Bool
    let deletedItems: Int
    let bytesFreed: Int64
    let freeSpaceBefore: Int64
    let freeSpaceAfter: Int64
    let skipped: [SkippedJSON]
    let inUseBy: [String]
}

// MARK: - Scan

/// Draws scan progress on stderr when somebody is watching.
func progressPrinter(json: Bool) -> ScanProgressHandler? {
    guard !json, isatty(fileno(stderr)) != 0 else { return nil }
    return { progress in
        let count = progress.total > 0 ? "\(Int(progress.fraction * 100))%  \(formatBytes(progress.bytesFound))  " : ""
        FileHandle.standardError.write(Data("\r\u{1B}[K\(count)\(progress.currentTargetName)".utf8))
    }
}

func clearProgress(json: Bool) {
    guard !json, isatty(fileno(stderr)) != 0 else { return }
    FileHandle.standardError.write(Data("\r\u{1B}[K".utf8))
}

func column(_ text: String) -> String {
    text.count < 10 ? text.padding(toLength: 10, withPad: " ", startingAt: 0) : text + " "
}

func plural(_ count: Int, _ noun: String) -> String {
    "\(count) \(noun)\(count == 1 ? "" : "s")"
}

func runScan(engine: CleanerEngine, levels: Set<CleanupLevel>, json: Bool) async -> Int32 {
    let result = await engine.scan(levels: levels, progress: progressPrinter(json: json))
    clearProgress(json: json)
    let found = CleanupLevel.allCases.compactMap { result.levelResults[$0] }

    if json {
        emitJSON(ScanJSON(
            scannedAt: result.scannedAt,
            totalBytes: result.totalBytes,
            levels: found.map { level in
                LevelJSON(
                    level: level.level.rawValue,
                    name: levelName(level.level),
                    totalBytes: level.totalBytes,
                    targets: level.targetResults.filter { !$0.resolvedPaths.isEmpty }.map { target in
                        TargetJSON(
                            id: target.id,
                            name: target.target.displayName,
                            category: target.target.category,
                            bytes: target.totalBytes,
                            onDiskBytes: target.resolvedPaths.reduce(0) { $0 + $1.onDiskBytes },
                            items: target.resolvedPaths.count,
                            autoSelected: !target.target.needsUserSelection,
                            inUseBy: target.usedBy
                        )
                    }
                )
            }
        ))
        return 0
    }

    for level in found {
        print("\(level.level.title) - \(formatBytes(level.totalBytes))")
        let rows = level.targetResults.filter { !$0.resolvedPaths.isEmpty }.sorted { $0.totalBytes > $1.totalBytes }
        for row in rows {
            var notes: [String] = []
            if row.target.needsUserSelection { notes.append("manual pick in the app") }
            if !row.usedBy.isEmpty {
                let busy = row.resolvedPaths.filter { $0.inUseBy != nil }.reduce(0) { $0 + $1.estimatedBytes }
                notes.append("\(formatBytes(busy)) in use by \(row.usedBy.prefix(3).joined(separator: ", "))")
            }
            let onDisk = row.resolvedPaths.reduce(0) { $0 + $1.onDiskBytes }
            if onDisk - row.totalBytes > 100_000_000 {
                notes.append("\(formatBytes(onDisk)) on disk, the rest is shared with files that stay")
            }
            let note = notes.isEmpty ? "" : "  (" + notes.joined(separator: "; ") + ")"
            print("  \(column(formatBytes(row.totalBytes)))\(row.target.displayName)\(note)")
        }
        if rows.isEmpty { print("  nothing found") }
        print("")
    }
    print("Total: \(formatBytes(result.totalBytes))")
    return 0
}

// MARK: - Clean

func runClean(engine: CleanerEngine, level: CleanupLevel, args: ParsedArgs) async -> Int32 {
    let scan = await engine.scan(levels: [level], progress: progressPrinter(json: args.json))
    clearProgress(json: args.json)
    guard let result = scan.levelResults[level] else {
        errPrint("Scan failed for level \(levelName(level)).")
        return 1
    }
    return await clean(
        result.selectedPaths, scan: scan, engine: engine, args: args,
        level: levelName(level), inUseBy: result.runningAppsToQuit)
}

func runFree(engine: CleanerEngine, amount: Int64, args: ParsedArgs) async -> Int32 {
    let scan = await engine.scan(progress: progressPrinter(json: args.json))
    clearProgress(json: args.json)
    let plan = RoomPlanner.plan(goal: amount, in: scan, includingManualPicks: false)
    let items = scan.targetResults.flatMap(\.resolvedPaths).filter { plan.picked.contains($0.id) }
    if !args.json && !plan.isEnough {
        print("Dusty can pick \(formatBytes(plan.pickedBytes)) on its own, \(formatBytes(plan.missingBytes)) short of \(formatBytes(amount)).")
        if !plan.suggestions.isEmpty {
            print("You could remove these yourself:")
            for item in plan.suggestions { print("  \(column(formatBytes(item.estimatedBytes)))\(item.displayName)") }
        }
        print("")
    }
    return await clean(items, scan: scan, engine: engine, args: args, level: nil, inUseBy: [])
}

func clean(
    _ items: [ResolvedPath], scan: FullScanResult, engine: CleanerEngine, args: ParsedArgs,
    level: String?, inUseBy: [String]
) async -> Int32 {
    func printBusy() {
        if !inUseBy.isEmpty { print("Skipped what is in use by \(inUseBy.joined(separator: ", ")).") }
    }
    let planned = items.reduce(0) { $0 + $1.estimatedBytes }

    if items.isEmpty {
        if args.json {
            emitJSON(CleanJSON(level: level, dryRun: args.dryRun, movedToTrash: args.trash,
                               deletedItems: 0, bytesFreed: 0, freeSpaceBefore: 0, freeSpaceAfter: 0,
                               skipped: [], inUseBy: inUseBy))
        } else {
            print("Nothing to clean.")
            printBusy()
        }
        return 0
    }

    if !args.yes && !args.dryRun {
        // Plan only. The full path list is the product's whole point: show it.
        print("Would delete \(plural(items.count, "item")) (\(formatBytes(planned))):\n")
        for item in items.sorted(by: { $0.estimatedBytes > $1.estimatedBytes }) {
            print("  \(column(formatBytes(item.estimatedBytes)))\(item.path)")
        }
        print("")
        printBusy()
        print("Nothing deleted. Run again with --yes to delete\(args.trash ? " (items go to the Trash)" : ""), or --dry-run to log only.")
        return 0
    }

    var options = CleanerOptions()
    options.dryRun = args.dryRun
    options.disposal = args.trash ? .trash : .delete
    let result = await engine.delete(paths: items, targets: scan.targetResults.map(\.target), options: options)

    if args.json {
        emitJSON(CleanJSON(
            level: level,
            dryRun: args.dryRun,
            movedToTrash: args.trash && !args.dryRun,
            deletedItems: result.entries.count,
            bytesFreed: result.bytesFreed,
            freeSpaceBefore: result.freeSpaceBefore,
            freeSpaceAfter: result.freeSpaceAfter,
            skipped: result.skippedPaths.map { SkippedJSON(path: $0.path, reason: $0.reason) },
            inUseBy: inUseBy
        ))
    } else {
        let done = "\(plural(result.entries.count, "item")), \(formatBytes(result.bytesFreed))"
        if args.dryRun {
            print("Dry run: \(done). Nothing deleted.")
        } else if args.trash {
            print("Moved to the Trash: \(done).")
        } else {
            print("Cleaned: \(done).")
        }
        printBusy()
        if !result.skippedPaths.isEmpty {
            print("Skipped \(plural(result.skippedPaths.count, "item")):")
            for skip in result.skippedPaths.prefix(20) { print("  \(skip.path): \(skip.reason)") }
        }
        print("Deletion log: \(engine.logFileURL.path)")
    }
    return result.entries.isEmpty && !result.skippedPaths.isEmpty ? 1 : 0
}

// MARK: - Targets

func runTargets(json: Bool) -> Int32 {
    if json {
        struct Entry: Encodable {
            let id: String
            let name: String
            let level: Int
            let category: String
            let paths: [String]
            let manualPick: Bool
        }
        emitJSON(CleanupTargetRegistry.all.map {
            Entry(id: $0.id, name: $0.displayName, level: $0.level.rawValue,
                  category: $0.category, paths: $0.pathTemplates, manualPick: $0.needsUserSelection)
        })
        return 0
    }
    for level in CleanupLevel.allCases {
        print("\(level.title)")
        for target in CleanupTargetRegistry.targets(for: level) {
            let mark = target.needsUserSelection ? " (manual pick)" : ""
            print("  \(target.displayName)\(mark)")
            for template in target.pathTemplates { print("      \(template)") }
        }
        print("")
    }
    return 0
}

// MARK: - Memory

struct MemoryAppJSON: Encodable {
    let name: String
    let bundlePath: String?
    let bundleIdentifier: String?
    let pids: [Int32]
    let processes: Int
    let bytes: Int64
}

struct MemoryJSON: Encodable {
    let sampledAt: Date
    let pressure: String
    let totalBytes: Int64
    let usedBytes: Int64
    let availableBytes: Int64
    let appBytes: Int64
    let wiredBytes: Int64
    let compressedBytes: Int64
    let cachedFilesBytes: Int64
    let swapUsedBytes: Int64
    let swapTotalBytes: Int64
    let apps: [MemoryAppJSON]
}

func pressureName(_ pressure: MemoryPressure) -> String {
    switch pressure {
    case .normal: return "normal"
    case .warning: return "elevated"
    case .critical: return "high"
    }
}

func runMemory(top: Int, json: Bool) -> Int32 {
    guard let snapshot = MemoryMonitor().snapshot() else {
        errPrint("Could not read memory statistics.")
        return 1
    }
    let apps = NSWorkspace.shared.runningApplications
    let appPIDs = Set(apps.compactMap { $0.activationPolicy == .prohibited ? nil : $0.processIdentifier })
    let groups = AppMemoryGrouping.group(ProcessMemoryScanner.sample(), appPIDs: appPIDs, excludingPIDs: [getpid()])
    let running = Dictionary(apps.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
    let shown = Array(groups.prefix(top))
    func name(_ group: AppMemoryUsage) -> String {
        running[group.leaderPID]?.localizedName ?? group.name
    }

    if json {
        emitJSON(MemoryJSON(
            sampledAt: snapshot.sampledAt,
            pressure: pressureName(snapshot.pressure),
            totalBytes: snapshot.totalBytes,
            usedBytes: snapshot.usedBytes,
            availableBytes: snapshot.availableBytes,
            appBytes: snapshot.appBytes,
            wiredBytes: snapshot.wiredBytes,
            compressedBytes: snapshot.compressedBytes,
            cachedFilesBytes: snapshot.cachedFilesBytes,
            swapUsedBytes: snapshot.swapUsedBytes,
            swapTotalBytes: snapshot.swapTotalBytes,
            apps: shown.map { group in
                MemoryAppJSON(
                    name: name(group),
                    bundlePath: group.bundlePath,
                    bundleIdentifier: running[group.leaderPID]?.bundleIdentifier,
                    pids: group.pids,
                    processes: group.processCount,
                    bytes: group.footprintBytes
                )
            }
        ))
        return 0
    }

    let format = MemorySnapshot.formatBytes
    func row(_ label: String, _ bytes: Int64, _ note: String = "") -> String {
        "  \(label.padding(toLength: 14, withPad: " ", startingAt: 0)) \(format(bytes).padding(toLength: 9, withPad: " ", startingAt: 0))\(note)"
    }
    print("Memory: \(format(snapshot.usedBytes)) used of \(format(snapshot.totalBytes)), pressure \(pressureName(snapshot.pressure))")
    print(row("App memory", snapshot.appBytes))
    print(row("Wired", snapshot.wiredBytes))
    print(row("Compressed", snapshot.compressedBytes))
    print(row("Cached files", snapshot.cachedFilesBytes, "  macOS hands this back on demand"))
    if snapshot.swapUsedBytes > 0 {
        print(row("Swap used", snapshot.swapUsedBytes))
    }
    print("")
    print("Using the most memory:")
    for group in shown {
        let size = format(group.footprintBytes).padding(toLength: 10, withPad: " ", startingAt: 0)
        let processes = group.processCount == 1 ? "" : " (\(group.processCount) processes)"
        print("  \(size) \(name(group))\(processes)")
    }
    if shown.isEmpty { print("  nothing to show") }
    print("")
    print("Read-only: nothing was quit. Quit apps from Dusty's Memory screen, or with Cmd-Q.")
    return 0
}

// MARK: - Entry point

let rawArgs = Array(CommandLine.arguments.dropFirst())

guard let args = parseArgs(rawArgs.isEmpty ? ["help"] : rawArgs) else {
    errPrint(usage)
    exit(64)
}

switch args.command {
case "help", "--help", "-h":
    print(usage)
case "version":
    print("dusty \(cliVersion)")
case "targets":
    exit(runTargets(json: args.json))
case "scan":
    guard let levelSet = levels(from: args.level, defaultAll: true) else {
        errPrint("Unknown level '\(args.level ?? "")'. Use safe, developer, deep, or all.")
        exit(64)
    }
    let engine = CleanerEngine()
    exit(await runScan(engine: engine, levels: levelSet, json: args.json))
case "memory":
    exit(runMemory(top: args.top ?? 10, json: args.json))
case "clean":
    guard let levelSet = levels(from: args.level, defaultAll: false), levelSet.count == 1,
          let level = levelSet.first else {
        errPrint("clean needs a single level: safe, developer, or deep.")
        exit(64)
    }
    let engine = CleanerEngine()
    exit(await runClean(engine: engine, level: level, args: args))
case "free":
    exit(await runFree(engine: CleanerEngine(), amount: args.amount ?? 0, args: args))
default:
    errPrint(usage)
    exit(64)
}
