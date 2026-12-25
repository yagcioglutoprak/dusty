import XCTest
@testable import CleanerEngine

/// A clean waits in Dusty's own folder until its undo time is over.
final class UndoTests: TestHomeCase {
    private let undoable = CleanerOptions(disposal: .undoable(trashIrreplaceable: false))

    private func holdingFolder() -> [String] {
        (try? fileManager.contentsOfDirectory(atPath: path("Library/Application Support/Dusty/Undo"))) ?? []
    }

    func testCleanThenUndoPutsEverythingBack() async throws {
        try write("Library/Caches/com.example.app/a/b/blob", bytes: 10_000)
        try write("Library/Caches/loose.bin")
        let engine = engine()
        let scan = await engine.scanTarget(target("user-caches"))
        let result = await engine.delete(paths: scan.resolvedPaths, targets: [scan.target], options: undoable)
        XCTAssertEqual(result.entries.count, 2)
        XCTAssertFalse(result.entries.contains(where: \.movedToTrash))
        XCTAssertFalse(exists("Library/Caches/com.example.app"))

        let restored = engine.restore(result.entries)
        XCTAssertEqual(restored.restoredCount, 2)
        XCTAssertTrue(exists("Library/Caches/com.example.app/a/b/blob"))
        XCTAssertTrue(exists("Library/Caches/loose.bin"))
        XCTAssertEqual(holdingFolder(), [], "Nothing is left behind")
    }

    func testPurgeFreesTheSpace() async throws {
        try write("Library/Caches/com.example.app/blob")
        let engine = engine()
        let scan = await engine.scanTarget(target("user-caches"))
        let result = await engine.delete(paths: scan.resolvedPaths, targets: [scan.target], options: undoable)
        XCTAssertEqual(holdingFolder().count, 1)
        XCTAssertEqual(engine.purge(result.entries), 1)
        XCTAssertEqual(holdingFolder(), [])
    }

    func testAnInterruptedUndoWindowIsFinishedAtTheNextLaunch() async throws {
        try write("Library/Caches/com.example.app/blob")
        let first = engine()
        let scan = await first.scanTarget(target("user-caches"))
        _ = await first.delete(paths: scan.resolvedPaths, targets: [scan.target], options: undoable)
        engine().purgeLeftovers()
        XCTAssertEqual(holdingFolder(), [])
    }

    func testReadOnlyPackageStoresCanBeCleaned() async throws {
        // Go marks everything in its module cache read-only.
        try write("Library/Caches/go-build/module/inner/file")
        chmod(path("Library/Caches/go-build/module/inner"), 0o555)
        chmod(path("Library/Caches/go-build/module"), 0o555)
        let engine = engine()
        let scan = await engine.scanTarget(target("go-cache"))
        let result = await engine.delete(paths: scan.resolvedPaths, targets: [scan.target], options: undoable)
        XCTAssertTrue(result.skippedPaths.isEmpty)
        XCTAssertEqual(engine.purge(result.entries), 1)
        XCTAssertEqual(holdingFolder(), [])
    }

    func testUndoNeverReplacesWhatTheAppMadeMeanwhile() async throws {
        try write("Library/Caches/com.example.app/blob", bytes: 10)
        let engine = engine()
        let scan = await engine.scanTarget(target("user-caches"))
        let result = await engine.delete(paths: scan.resolvedPaths, targets: [scan.target], options: undoable)
        try write("Library/Caches/com.example.app/new", bytes: 20)
        let restored = engine.restore(result.entries)
        XCTAssertEqual(restored.restoredCount, 0)
        XCTAssertEqual(restored.failures.count, 1)
        XCTAssertTrue(exists("Library/Caches/com.example.app/new"))
        XCTAssertEqual(holdingFolder().count, 1, "The old copy is still there")
    }

    func testPurgeNeverTouchesTheTrash() throws {
        let trashed = try write(".Trash/holiday.jpg")
        let entry = DeletionEntry(
            path: path("Library/Caches/x"), bytes: 1, movedToTrash: true, dryRun: false,
            trashedPath: trashed, targetID: "user-caches")
        XCTAssertEqual(engine().purge([entry]), 0)
        XCTAssertTrue(exists(".Trash/holiday.jpg"))
    }

    // MARK: - Trash

    func testRecentTrashIsListedButNotTicked() async throws {
        try write(".Trash/yesterday.pdf")
        let result = await engine().scanTarget(target("empty-trash"))
        XCTAssertEqual(result.resolvedPaths.count, 1)
        XCTAssertFalse(result.resolvedPaths[0].isSelected)
    }

    func testTheTrashIsNeverEmptiedWithoutSomebodyWatching() {
        XCTAssertTrue(target("empty-trash").attendedOnly)
        XCTAssertEqual(target("empty-trash").comeback, .never)
    }
}
