import XCTest
@testable import CleanerEngine

/// Dusty never deletes what a running program is using.
final class InUseTests: TestHomeCase {
    func testAnOpenFileIsSeenWithItsRealProcess() throws {
        let file = try write("Library/Caches/com.example.app/cache.db")
        try write("Library/Caches/com.example.other/cache.db")
        let handle = try XCTUnwrap(FileHandle(forReadingAtPath: file))
        defer { try? handle.close() }

        let usage = UsageSnapshot.take(home: home.path)
        XCTAssertNotNil(usage.program(using: path("Library/Caches/com.example.app")))
        XCTAssertNil(usage.program(using: path("Library/Caches/com.example.other")))
        XCTAssertNil(usage.program(using: path("Library/Caches/com.example")), "A name that only starts the same")
    }

    func testAScriptIsSeenByItsArguments() throws {
        // `npx some-server` runs as `node <path in the npm cache>`; no file stays open.
        let script = try write(".npm/_npx/abc/server.js")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 30; true", script]
        try process.run()
        defer { process.terminate() }
        let usage = UsageSnapshot.take(home: home.path)
        XCTAssertNotNil(usage.program(using: path(".npm/_npx/abc")))
    }

    func testARunningAppKeepsItsCacheEvenWithNoFileOpen() async throws {
        try write("Library/Caches/com.spotify.client/blob")
        let engine = engine(usage: usage(apps: ["com.spotify.client": "Spotify"]))
        let result = await engine.scanTarget(target("user-caches"))
        XCTAssertEqual(result.resolvedPaths.first?.inUseBy, "Spotify")
        XCTAssertEqual(result.selectedCount, 0)
        XCTAssertEqual(result.usedBy, ["Spotify"])
    }

    func testOneOpenFileProtectsAllCachesOfADesktopApp() async throws {
        for folder in ["Code Cache", "GPUCache", "Cache"] {
            try write("Library/Application Support/Claude/\(folder)/data_0")
        }
        let open = usage(["Library/Application Support/Claude/Local Storage/LOCK": "Claude"])
        let result = await engine(usage: open).scanTarget(target("desktop-app-caches"))
        XCTAssertEqual(result.resolvedPaths.count, 3)
        XCTAssertTrue(result.resolvedPaths.allSatisfy { $0.inUseBy == "Claude" })
    }

    func testARunningToolDoesNotLockTheWholePackageStore() async throws {
        try write(".cache/uv/archive-v0/running/tool.py", bytes: 100_000)
        try write(".cache/uv/archive-v0/idle/tool.py", bytes: 200_000)
        try write(".cache/uv/wheels-v5/index")
        let open = usage([".cache/uv/archive-v0/running/tool.py": "python3"])
        let engine = engine(usage: open)

        let scan = await engine.scanTarget(target("uv-cache"))
        let archive = try XCTUnwrap(scan.resolvedPaths.first { $0.displayName == "archive-v0" })
        XCTAssertNil(archive.inUseBy)
        XCTAssertEqual(archive.keptPaths, [path(".cache/uv/archive-v0/running")])
        XCTAssertEqual(archive.estimatedBytes, 200_704, "Only the idle tool counts")

        let options = CleanerOptions(disposal: .undoable(trashIrreplaceable: false))
        let result = await engine.delete(paths: scan.resolvedPaths, targets: [scan.target], options: options)
        XCTAssertTrue(exists(".cache/uv/archive-v0/running/tool.py"))
        XCTAssertFalse(exists(".cache/uv/archive-v0/idle"))
        XCTAssertFalse(exists(".cache/uv/wheels-v5"))
        XCTAssertTrue(result.skippedPaths.isEmpty)
        XCTAssertEqual(log.entries.count, 2, "One log line per item, however it was taken apart")

        XCTAssertTrue(engine.restore(result.entries).failures.isEmpty)
        XCTAssertTrue(exists(".cache/uv/archive-v0/idle/tool.py"))
        XCTAssertTrue(exists(".cache/uv/wheels-v5/index"))
    }

    func testAnAppStartedAfterTheScanIsRespected() async throws {
        let file = try write("Library/Caches/com.example.app/cache.db")
        let running = Flag()
        let open = usage(["Library/Caches/com.example.app/cache.db": "Example"])
        let engine = engine { running.isOn ? open : .none }

        let scan = await engine.scanTarget(target("user-caches"))
        XCTAssertEqual(scan.selectedCount, 1)
        running.isOn = true
        let result = await engine.delete(paths: scan.resolvedPaths, targets: [scan.target], options: CleanerOptions())
        XCTAssertTrue(fileManager.fileExists(atPath: file))
        XCTAssertEqual(result.skippedPaths.count, 1)
        XCTAssertEqual(result.bytesFreed, 0)
    }

    func testRefreshNoticesThatAnAppWasQuit() async throws {
        try write("Library/Caches/com.example.app/cache.db")
        let running = Flag()
        running.isOn = true
        let apps = usage(apps: ["com.example.app": "Example"])
        let engine = engine { running.isOn ? apps : .none }
        let scan = await engine.scan(levels: [.safe])
        XCTAssertEqual(scan.levelResults[.safe]?.selectedCount, 0)
        running.isOn = false
        let refreshed = await engine.refreshingUsage(of: scan)
        XCTAssertEqual(refreshed.levelResults[.safe]?.selectedCount, 1)
        XCTAssertEqual(refreshed.scannedAt, scan.scannedAt)
        XCTAssertEqual(refreshed.totalBytes, scan.totalBytes)
    }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isOn: Bool {
        get { lock.lock(); defer { lock.unlock() }; return value }
        set { lock.lock(); defer { lock.unlock() }; value = newValue }
    }
}
