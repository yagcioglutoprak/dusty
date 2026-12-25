import XCTest
@testable import CleanerEngine

/// Every folder belongs to one target. Dusty 2 counted ~/Library/Caches/Homebrew as an
/// app cache and again as Homebrew's, and deleted it with a tap on "Clean Safe".
final class OwnershipTests: TestHomeCase {
    func testADeveloperCacheIsNotAnAppCacheToo() async throws {
        try write("Library/Caches/com.example.app/blob")
        try write("Library/Caches/Homebrew/downloads/blob")
        try write("Library/Caches/pip/http/blob")
        try write("Library/Caches/Google/Chrome/Default/blob")
        try write("Library/Caches/Google/OtherTool/blob")

        let scan = await engine().scan(levels: [.safe, .developer])
        let byTarget = Dictionary(uniqueKeysWithValues: scan.targetResults.map { ($0.target.id, $0.resolvedPaths.map(\.path)) })
        XCTAssertEqual(byTarget["user-caches"], [
            path("Library/Caches/Google/OtherTool"), path("Library/Caches/com.example.app"),
        ])
        XCTAssertEqual(byTarget["homebrew-cache"], [path("Library/Caches/Homebrew/downloads")])
        XCTAssertEqual(byTarget["pip-cache"], [path("Library/Caches/pip/http")])
        XCTAssertEqual(byTarget["chrome-cache"], [path("Library/Caches/Google/Chrome/Default")])

        let paths = scan.targetResults.flatMap(\.resolvedPaths).map(\.path)
        XCTAssertEqual(paths.count, Set(paths).count, "No item may be listed twice")
        for path in paths {
            XCTAssertFalse(paths.contains { $0 != path && $0.hasPrefix(path + "/") }, "\(path) contains another item")
        }
    }

    func testTheOuterTargetCannotTakeTheInnerOne() throws {
        try write("Library/Caches/Google/Chrome/Default/blob")
        let validator = validator()
        let caches = target("user-caches")
        for refused in ["Library/Caches/Homebrew", "Library/Caches/Google", "Library/Caches/Google/Chrome/Default"] {
            guard case .failure(.prohibitedPath) = validator.validateDeletionPath(path(refused), for: caches) else {
                XCTFail("\(refused) belongs to another target")
                continue
            }
        }
        XCTAssertNil(validator.validateDeletionPath(path("Library/Caches/com.example.app"), for: caches).error)
    }

    func testCrashReportsAreNotAppLogs() async throws {
        try write("Library/Logs/DiagnosticReports/app.ips")
        try write("Library/Logs/SomeApp/run.log")
        let result = await engine().scanTarget(target("user-logs"))
        XCTAssertEqual(result.resolvedPaths.map(\.path), [path("Library/Logs/SomeApp")])
    }

    func testPoetryEnvironmentsAndDartToolsStay() async throws {
        try write("Library/Caches/pypoetry/virtualenvs/my-app/bin/python")
        try write("Library/Caches/pypoetry/cache/blob")
        try write(".pub-cache/bin/fvm")
        try write(".pub-cache/hosted/package")
        let scan = await engine().scan(levels: [.safe, .developer])
        let paths = scan.targetResults.flatMap(\.resolvedPaths).map(\.path)
        XCTAssertEqual(Set(paths), [path("Library/Caches/pypoetry/cache/blob"), path(".pub-cache/hosted")])
    }

    func testDownloadedModelsAreNeverSwept() async throws {
        // llama.cpp keeps its models in the cache folder every app shares.
        try write("Library/Caches/llama.cpp/model.gguf")
        let scan = await engine().scan(levels: [.safe])
        XCTAssertTrue(scan.targetResults.flatMap(\.resolvedPaths).isEmpty)
    }

    func testAVolumeMountedInsideAnItemProtectsIt() throws {
        try write("Library/Caches/com.example.app/blob")
        let caches = target("user-caches")
        let real = validator().scope(for: caches)
        let scope = CleanupScope(
            target: caches, roots: real.roots, offLimits: [],
            mountPoints: [path("Library/Caches/com.example.app/mnt")])
        guard case .failure(.outsideBootVolume) = validator().validate(path("Library/Caches/com.example.app"), in: scope) else {
            return XCTFail("Deleting the folder would empty the volume mounted in it")
        }
    }

    func testATargetForAWholeAppFolderIsRefused() {
        // A mistake in the registry must not be enough to delete an app's data.
        let mistake = CleanupTarget(
            id: "mistake", displayName: "Mistake", level: .safe,
            pathTemplates: ["~/Library/Application Support/Notes"], category: "Test", deletesContentsNotDirectory: true)
        let validator = validator([mistake])
        XCTAssertNotNil(validator.validateDeletionPath(path("Library/Application Support/Notes/data.db"), for: mistake).error)
    }

    func testMailMessagesAndCloudFilesAreOutOfReach() {
        for folder in ["Library/Mail", "Library/Messages", "Library/Mobile Documents", "Library/Keychains",
                       "Library/CloudStorage", "Documents", "Pictures"] {
            let mistake = CleanupTarget(
                id: "mistake", displayName: "Mistake", level: .safe,
                pathTemplates: ["~/" + folder], category: "Test", deletesContentsNotDirectory: true)
            guard case .failure(.prohibitedPath) = validator([mistake])
                .validateDeletionPath(path(folder + "/x"), for: mistake) else {
                XCTFail("\(folder) must be prohibited whatever the registry says")
                continue
            }
        }
    }
}
