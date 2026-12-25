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
        XCTAssertEqual(holdingFolder().count, 1, "Another copy of Dusty may still undo this one")
        engine().purgeLeftovers(olderThan: 0)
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
        XCTAssertEqual(holdingFolder(), [], "The old copy went to the Trash, not away")
    }

    func testQuittingFinishesTheClean() async throws {
        try write("Library/Caches/com.example.app/blob")
        let engine = engine()
        let scan = await engine.scanTarget(target("user-caches"))
        let result = await engine.delete(paths: scan.resolvedPaths, targets: [scan.target], options: undoable)
        engine.purgeAfterQuit(result.entries)
        let deadline = Date().addingTimeInterval(5)
        while !holdingFolder().isEmpty, Date() < deadline { usleep(20_000) }
        XCTAssertEqual(holdingFolder(), [])
    }

    // MARK: - Things that go wrong

    func testALockedFileDoesNotKeepTheSpaceForever() async throws {
        try write("Library/Caches/com.example.app/a")
        let locked = try write("Library/Caches/com.example.app/deep/locked")
        chflags(locked, UInt32(UF_IMMUTABLE))
        let engine = engine()
        let scan = await engine.scanTarget(target("user-caches"))
        let result = await engine.delete(paths: scan.resolvedPaths, targets: [scan.target], options: undoable)
        XCTAssertEqual(engine.purge(result.entries), 1)
        XCTAssertEqual(holdingFolder(), [])
    }

    func testADeleteThatStopsHalfwayIsReported() async throws {
        for index in 0..<50 { try write("Library/Caches/com.example.app/a\(index)", bytes: 20_000) }
        let locked = try write("Library/Caches/com.example.app/z/locked")
        chflags(locked, UInt32(UF_IMMUTABLE))
        defer { chflags(locked, 0) }
        let engine = engine()
        let scan = await engine.scanTarget(target("user-caches"))
        let result = await engine.delete(
            paths: scan.resolvedPaths, targets: [scan.target], options: CleanerOptions(disposal: .delete))
        let left = SizeCalculator().reclaimableSize(at: path("Library/Caches/com.example.app"))
        XCTAssertTrue(fileManager.fileExists(atPath: locked), "Nobody confirmed this one, so the lock holds")
        XCTAssertEqual(result.skippedPaths.count, 1)
        XCTAssertGreaterThan(result.bytesFreed, 0)
        XCTAssertEqual(result.bytesFreed, scan.resolvedPaths[0].estimatedBytes - left)
        XCTAssertEqual(try log.loadAll().map(\.bytes), [result.bytesFreed])
    }

    func testOutOfSpaceIsRecognized() {
        XCTAssertTrue(HoldingArea.isOutOfSpace(NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))))
        XCTAssertTrue(HoldingArea.isOutOfSpace(CocoaError(.fileWriteOutOfSpace)))
        XCTAssertTrue(HoldingArea.isOutOfSpace(NSError(domain: NSCocoaErrorDomain, code: 512, userInfo: [
            NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))])))
        XCTAssertFalse(HoldingArea.isOutOfSpace(NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))))
    }

    /// Needs a small disk of its own: set `DUSTY_SMALL_DISK` to its mount point.
    func testAFullDiskCanStillBeCleaned() async throws {
        guard let disk = ProcessInfo.processInfo.environment["DUSTY_SMALL_DISK"] else {
            throw XCTSkip("DUSTY_SMALL_DISK is not set")
        }
        let home = URL(fileURLWithPath: disk + "/home-" + UUID().uuidString)
        let cache = home.path + "/Library/Caches/com.example.app"
        try fileManager.createDirectory(atPath: cache, withIntermediateDirectories: true)
        try Data(count: 3_000_000).write(to: URL(fileURLWithPath: cache + "/blob"))
        let engine = CleanerEngine(
            validator: SafetyValidator(homeDirectory: home, bootVolumeURL: home, allowedTargets: CleanupTargetRegistry.all),
            sizeCalculator: SizeCalculator(), deletionLog: log, homeDirectory: home, usage: { .none }, asksOtherTools: false)
        engine.purgeLeftovers()
        let scan = await engine.scanTarget(target("user-caches"))

        let filler = home.path + "/filler"
        fileManager.createFile(atPath: filler, contents: nil)
        let file = Darwin.open(filler, O_WRONLY)
        for size in [1 << 20, 1 << 12, 1] {
            let block = [UInt8](repeating: 7, count: size)
            while Darwin.write(file, block, size) == size {}
        }
        Darwin.close(file)

        let first = await engine.delete(paths: scan.resolvedPaths, targets: [scan.target], options: undoable)
        print("full disk: cleaned \(first.entries.count), without room \(first.pathsWithoutRoomForUndo.count)")
        if first.entries.isEmpty {
            XCTAssertEqual(first.pathsWithoutRoomForUndo, scan.resolvedPaths.map(\.path))
            let second = await engine.delete(
                paths: scan.resolvedPaths, targets: [scan.target], options: CleanerOptions(disposal: .delete))
            XCTAssertEqual(second.entries.count, 1)
        } else {
            XCTAssertEqual(engine.purge(first.entries), 1)
        }
        XCTAssertFalse(fileManager.fileExists(atPath: cache))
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

    func testTheTrashIsListedButNeverTicked() async throws {
        // Edited a year ago, thrown away just now: its age is the time in the Trash.
        try write(".Trash/contract.pdf", daysOld: 365)
        let result = await engine().scanTarget(target("empty-trash"))
        let item = try XCTUnwrap(result.resolvedPaths.first)
        XCTAssertFalse(item.isSelected)
        XCTAssertNil(RoomPlanner.regret(item, of: result.target, now: Date()), "Too recent for a plan to take it")
        XCTAssertNotNil(RoomPlanner.regret(item, of: result.target, now: Date().addingTimeInterval(31 * 86400)))
    }

    func testEverythingAtTheSafeLevelCanBeUndone() {
        // The button on the home screen promises that.
        for target in CleanupTargetRegistry.level1 {
            XCTAssertFalse(target.bypassesTrash, target.id)
            XCTAssertNotEqual(target.comeback, .never, target.id)
            XCTAssertEqual(target.action, .files, target.id)
        }
    }

    func testTheTrashIsNeverEmptiedWithoutSomebodyWatching() {
        XCTAssertTrue(target("empty-trash").attendedOnly)
        XCTAssertEqual(target("empty-trash").comeback, .never)
    }
}
