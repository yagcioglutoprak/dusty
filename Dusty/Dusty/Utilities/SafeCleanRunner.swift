import Foundation
import CleanerEngine

/// A clean nobody is watching: the schedule, the low-disk clean, and the Shortcuts action
/// all run through here. Only what is ticked by default, nothing in use, never the Trash,
/// and deleted at once: there is nobody in front of an undo button, and a clean for a
/// full disk has to free space now.
@MainActor
enum SafeCleanRunner {
    struct Outcome {
        let bytesFreed: Int64
        let itemCount: Int
        let skippedApps: [String]
    }

    static func run(engine: CleanerEngine, levels: [CleanupLevel] = [.safe]) async -> Outcome? {
        // Refuse to start if any clean (panel, Shortcuts, or auto-clean) is already in
        // flight: two deletes over the same targets would race on the filesystem and
        // skew the stats. nil here means "busy", distinct from a real failure.
        guard CleanCoordinator.shared.beginClean() else { return nil }
        defer { CleanCoordinator.shared.endClean() }

        let scan = await engine.scan(levels: Set(levels), sizingPolicy: .cached)
        var bytesFreed: Int64 = 0
        var itemCount = 0
        var skippedApps: Set<String> = []
        for level in levels {
            guard let found = scan.levelResults[level] else { continue }
            let targets = found.targetResults.filter { !$0.target.attendedOnly }
            let allowed = LevelScanResult(level: level, targetResults: targets)
            skippedApps.formUnion(allowed.runningAppsToQuit)
            guard allowed.hasSelection else { continue }

            let result = await engine.delete(
                paths: allowed.selectedPaths, targets: targets.map(\.target), options: CleanerOptions(disposal: .delete))
            CleanStatsStore.shared.record(level: level.rawValue, bytes: result.bytesFreed, items: result.entries.count)
            RefillStore.shared.record(result)
            bytesFreed += result.bytesFreed
            itemCount += result.entries.count
        }
        return Outcome(bytesFreed: bytesFreed, itemCount: itemCount, skippedApps: skippedApps.sorted())
    }
}
