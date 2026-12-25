import XCTest
@testable import CleanerEngine

/// Real data that lives inside cache folders, and folders Dusty does not know.
final class ProtectedDataTests: TestHomeCase {
    private func scan(_ id: String, usage: UsageSnapshot = .none) async -> [ResolvedPath] {
        await engine(usage: usage).scanTarget(target(id)).resolvedPaths
    }

    /// Everything a clean of the given targets removes when somebody ticks every box.
    private func cleanEverything(_ ids: [String]) async {
        let engine = engine()
        for id in ids {
            let scan = await engine.scanTarget(target(id))
            _ = await engine.delete(
                paths: scan.resolvedPaths, targets: [scan.target], options: CleanerOptions(disposal: .delete))
        }
    }

    func testRealDataInsideCachesSurvivesEvenWhenEverythingIsTicked() async throws {
        let data = [
            "Library/Caches/Adobe InDesign/Version 20.0/en_US/InDesign Recovery/dbTmp1",
            "Library/Caches/rclone/vfs/remote/not-uploaded.doc",
            "Library/Caches/huggingface/token",
            "Library/Caches/JetBrains/IntelliJIdea2026.2/LocalHistory/changes.storageData",
            "Library/Caches/Google/AndroidStudio2026.1.4/LocalHistory/changes.storageData",
            "Library/Caches/deno/location_data/abc/kv.sqlite3",
            "Library/Caches/ms-playwright/mcp-chrome-profile/Default/Cookies",
            "Library/Caches/ms-playwright-mcp/chrome-profile/Default/Cookies",
            "Library/Caches/org.R-project.R/R/renv/cache/v5/x",
            "Library/Caches/Coursier/jvm/openjdk/bin/java",
            "Library/Caches/pypoetry/virtualenvs/app/bin/python",
            ".cache/zsh/history",
            ".cache/pre-commit/patch1700000000-1",
            ".cache/chrome-devtools-mcp/chrome-profile/Default/Cookies",
            ".npm/_npx/abc/node_modules/@modelcontextprotocol/server-memory/dist/memory.jsonl",
            ".npm/bin/tool",
            ".npm/lib/node_modules/tool/index.js",
            ".pub-cache/credentials.json",
            ".pub-cache/bin/tool",
        ]
        let junk = [
            "Library/Caches/JetBrains/IntelliJIdea2026.2/caches/content.dat",
            "Library/Caches/Google/AndroidStudio2026.1.4/caches/content.dat",
            "Library/Caches/deno/npm/registry/x",
            "Library/Caches/ms-playwright/chromium-1200/chrome",
            "Library/Caches/com.example.app/blob",
            ".cache/pre-commit/repo1/file",
            ".npm/_cacache/index/x",
            ".npm/_npx/abc/node_modules/.bin/tool",
            ".pub-cache/hosted/pub.dev/x",
        ]
        for file in data + junk { try write(file) }
        await cleanEverything(CleanupTargetRegistry.all.filter { $0.action == .files }.map(\.id))
        for file in data { XCTAssertTrue(exists(file), "\(file) is not a cache") }
        for file in junk { XCTAssertFalse(exists(file), "\(file) is a cache") }
    }

    func testALinkedCacheFolderHidesNothing() async throws {
        try write("Library/Caches/huggingface/token")
        try write("Library/Caches/huggingface/hub/model/blob")
        try write("Library/Caches/uv/archive-v0/a")
        try write("Library/Caches/com.example.app/blob")
        try fileManager.createSymbolicLink(atPath: path(".cache"), withDestinationPath: path("Library/Caches"))

        let uv = await scan("uv-cache")
        XCTAssertEqual(uv.map(\.displayName), ["archive-v0"], "One folder under two names is listed once")
        for id in ["user-caches", "xdg-cache"] {
            let names = await scan(id).map(\.displayName)
            XCTAssertFalse(names.contains("huggingface"), id)
            XCTAssertFalse(names.contains("uv"), "\(id): uv has its own target")
        }
        await cleanEverything(["user-caches", "xdg-cache"])
        XCTAssertTrue(exists("Library/Caches/huggingface/token"))
        XCTAssertTrue(exists("Library/Caches/huggingface/hub/model/blob"))
        XCTAssertFalse(exists("Library/Caches/com.example.app"))
    }

    // MARK: - Unknown folders

    func testFoldersDustyDoesNotKnowAreListedButNeverTicked() async throws {
        try write(".cache/my-project/docker-compose.yml")
        try write(".cache/pip/http/x")
        try write("Library/Caches/com.spotify.client/Data/x")
        try write("Library/Caches/Some Tool/notes.db")

        let dotCache = await scan("xdg-cache")
        let own = try XCTUnwrap(dotCache.first { $0.displayName == "my-project" })
        XCTAssertTrue(own.isUnknown)
        XCTAssertFalse(own.isSelected)
        XCTAssertNil(RoomPlanner.regret(own, of: target("xdg-cache"), now: Date()), "No plan takes it")

        let caches = await scan("user-caches")
        XCTAssertEqual(caches.filter(\.isSelected).map(\.displayName), ["com.spotify.client"])
        XCTAssertEqual(caches.filter(\.isUnknown).map(\.displayName), ["Some Tool"])
    }

    // MARK: - What nobody ticked

    func testWhatCannotComeBackIsNeverTicked() {
        for target in CleanupTargetRegistry.all where target.comeback == .never {
            XCTAssertTrue(target.needsUserSelection, "\(target.id) does not come back, so somebody has to pick it")
        }
        XCTAssertTrue(target("telegram-media-cache").needsUserSelection, "Media of secret chats is in no cloud")
    }

    func testThePlanOfTheCommandLineTakesNoManualPicks() {
        func result(_ id: String, _ gigabytes: Int64) -> TargetScanResult {
            TargetScanResult(target: target(id), resolvedPaths: [ResolvedPath(
                id: id, path: "/" + id, displayName: id, targetID: id, estimatedBytes: gigabytes * 1_000_000_000,
                isSelected: false, lastModified: Date().addingTimeInterval(-90 * 86400))])
        }
        let scan = FullScanResult(levelResults: [.deep: LevelScanResult(level: .deep, targetResults: [
            result("stale-project-artifacts", 3), result("ios-firmware", 8), result("empty-trash", 4),
        ])])
        XCTAssertEqual(RoomPlanner.plan(goal: 5_000_000_000, in: scan, includingManualPicks: false).picked, [])
        XCTAssertFalse(RoomPlanner.plan(goal: 5_000_000_000, in: scan).picked.isEmpty)
    }
}
