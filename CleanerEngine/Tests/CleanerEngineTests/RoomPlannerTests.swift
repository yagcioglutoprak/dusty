import XCTest
@testable import CleanerEngine

/// "I need 20 GB" picks what somebody would miss least.
final class RoomPlannerTests: XCTestCase {
    private let gigabyte: Int64 = 1_000_000_000
    private let now = Date()

    private func item(_ target: String, _ name: String, gigabytes: Int64, daysOld: Double = 0,
                      selected: Bool = true, inUseBy: String? = nil) -> ResolvedPath {
        ResolvedPath(id: name, path: "/" + name, displayName: name, targetID: target,
                     estimatedBytes: gigabytes * gigabyte, isSelected: selected,
                     lastModified: now.addingTimeInterval(-daysOld * 86400), inUseBy: inUseBy)
    }

    private func scan(_ items: [ResolvedPath]) -> FullScanResult {
        var levels: [CleanupLevel: LevelScanResult] = [:]
        for level in CleanupLevel.allCases {
            let targets = CleanupTargetRegistry.targets(for: level).compactMap { target -> TargetScanResult? in
                let own = items.filter { $0.targetID == target.id }
                return own.isEmpty ? nil : TargetScanResult(target: target, resolvedPaths: own)
            }
            levels[level] = LevelScanResult(level: level, targetResults: targets)
        }
        return FullScanResult(levelResults: levels)
    }

    private func plan(_ gigabytes: Int64, _ items: [ResolvedPath]) -> RoomPlanner.Plan {
        RoomPlanner.plan(goal: gigabytes * gigabyte, in: scan(items), now: now)
    }

    func testAppCachesGoBeforeDownloadsAndOldBeforeNew() {
        let items = [
            item("npm-cache", "npm-new", gigabytes: 9),
            item("npm-cache", "npm-old", gigabytes: 3, daysOld: 90),
            item("user-caches", "cache", gigabytes: 2),
        ]
        XCTAssertEqual(plan(2, items).picked, ["cache"])
        XCTAssertEqual(plan(5, items).picked, ["cache", "npm-old"])
        XCTAssertEqual(plan(14, items).picked, ["cache", "npm-old", "npm-new"])
    }

    func testWhatTheGoalDoesNotNeedIsLeftOut() {
        let items = [
            item("npm-cache", "old-small", gigabytes: 1, daysOld: 90),
            item("gradle-cache", "recent-large", gigabytes: 20),
            item("pip-cache", "recent-medium", gigabytes: 4, daysOld: 20),
        ]
        // The large one covers the goal alone, so the others can stay.
        XCTAssertEqual(plan(20, items).picked, ["recent-large"])
    }

    func testNothingIrreplaceableIsPickedOnlySuggested() {
        let items = [
            item("user-caches", "cache", gigabytes: 2),
            item("xcode-archives", "archive", gigabytes: 8, selected: false),
            item("ollama-models", "model", gigabytes: 30, selected: false),
            item("empty-trash", "yesterday", gigabytes: 6, selected: false),
        ]
        let plan = plan(20, items)
        XCTAssertEqual(plan.picked, ["cache"])
        XCTAssertFalse(plan.isEnough)
        XCTAssertEqual(plan.missingBytes, 18 * gigabyte)
        XCTAssertEqual(plan.suggestions.map(\.id), ["model", "archive", "yesterday"])
    }

    func testOldTrashCounts() {
        XCTAssertEqual(plan(5, [item("empty-trash", "march", gigabytes: 6, daysOld: 60, selected: false)]).picked, ["march"])
    }

    func testBusyItemsAreNeitherPickedNorSuggested() {
        let items = [
            item("user-caches", "spotify", gigabytes: 12, inUseBy: "Spotify"),
            item("old-simulators", "iphone", gigabytes: 9, selected: false, inUseBy: "Simulator"),
        ]
        let plan = plan(5, items)
        XCTAssertTrue(plan.picked.isEmpty)
        XCTAssertTrue(plan.suggestions.isEmpty)
    }

    func testReachableIsWhatTheLargestPlanWouldPick() {
        let items = [
            item("user-caches", "cache", gigabytes: 2), item("npm-cache", "npm", gigabytes: 3),
            item("xcode-archives", "archive", gigabytes: 8, selected: false),
        ]
        XCTAssertEqual(RoomPlanner.reachableBytes(in: scan(items), now: now), 5 * gigabyte)
        XCTAssertEqual(plan(1000, items).pickedBytes, 5 * gigabyte)
    }

    func testAmountsFromTheCommandLine() {
        XCTAssertEqual(parseAmount("20GB"), 20 * gigabyte)
        XCTAssertEqual(parseAmount("20"), 20 * gigabyte)
        XCTAssertEqual(parseAmount("1.5 tb"), 1500 * gigabyte)
        XCTAssertEqual(parseAmount("1,5g"), 1_500_000_000)
        XCTAssertEqual(parseAmount("500MB"), 500_000_000)
        for wrong in ["", "GB", "-5", "0", "ten", "5PB", "20GBs", "--yes"] {
            XCTAssertNil(parseAmount(wrong), wrong)
        }
        XCTAssertEqual(parseArgs(["free", "20GB", "--yes"])?.amount, 20 * gigabyte)
        XCTAssertNil(parseArgs(["free"]))
        XCTAssertNil(parseArgs(["free", "--yes"]))
    }

    // MARK: - Refill

    func testACacheThatFillsUpWithinDaysIsNoticed() {
        var history = RefillHistory()
        let cleaned = DeletionResult(
            entries: [DeletionEntry(path: "/x", bytes: 6 * gigabyte, movedToTrash: false, dryRun: false, targetID: "npm-cache")],
            bytesFreed: 6 * gigabyte, skippedPaths: [], freeSpaceBefore: 0, freeSpaceAfter: 0)
        history.record(cleaned, date: now.addingTimeInterval(-5 * 86400))
        func result(_ gigabytes: Int64) -> TargetScanResult {
            TargetScanResult(target: CleanupTargetRegistry.target(id: "npm-cache")!,
                             resolvedPaths: [item("npm-cache", "npm", gigabytes: gigabytes)])
        }
        XCTAssertEqual(history.refilledWithinDays(result(5), now: now), 5)
        XCTAssertNil(history.refilledWithinDays(result(2), now: now), "Not full again yet")
        XCTAssertNil(history.refilledWithinDays(result(5), now: now.addingTimeInterval(30 * 86400)), "A month is normal")
    }
}
