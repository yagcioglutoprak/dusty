import XCTest
@testable import CleanerEngine

/// New Safe targets for app caches that live under Application Support, which the
/// blanket `~/Library/Caches` sweep does not reach. The safety requirement: only the
/// specific cache subfolder is reachable, never the app's whole Application Support
/// folder (which holds real data like workspaces and settings).
final class AppCacheTargetTests: XCTestCase {
    var fileManager: FileManager!
    var tempHome: URL!

    override func setUpWithError() throws {
        fileManager = FileManager.default
        tempHome = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: tempHome, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fileManager.removeItem(at: tempHome)
    }

    private func target(_ id: String) -> CleanupTarget {
        CleanupTargetRegistry.all.first { $0.id == id }!
    }

    private func validator(for t: CleanupTarget) -> SafetyValidator {
        SafetyValidator(fileManager: fileManager, homeDirectory: tempHome, bootVolumeURL: tempHome, allowedTargets: [t])
    }

    private func appSupport(_ relative: String) -> String {
        tempHome.appendingPathComponent("Library/Application Support/\(relative)").path
    }

    private func makeFolders(_ names: [String]) throws {
        for name in names {
            try fileManager.createDirectory(atPath: appSupport(name), withIntermediateDirectories: true)
            try Data(count: 64).write(to: URL(fileURLWithPath: appSupport(name + "/data_0")))
        }
    }

    func testAnyChromiumAppIsFoundByItsLayout() throws {
        try makeFolders(["Postman/Code Cache", "Postman/GPUCache", "Postman/Cache", "Postman/Local Storage"])
        let t = target("desktop-app-caches")
        XCTAssertEqual(Set(validator(for: t).resolveAllowlistedPaths(for: t)), [
            appSupport("Postman/Cache"), appSupport("Postman/Code Cache"), appSupport("Postman/GPUCache"),
        ])
    }

    func testAFolderCalledCacheIsNotEnough() throws {
        // Somebody's own app that keeps real files in "Cache", without Chromium's folders.
        try makeFolders(["Notes App/Cache", "Notes App/GPUCache"])
        let t = target("desktop-app-caches")
        XCTAssertTrue(validator(for: t).resolveAllowlistedPaths(for: t).isEmpty)
    }

    func testAppFolderAndRealDataNeverValidate() throws {
        try makeFolders(["Slack/Code Cache", "Slack/GPUCache", "Slack/Local Storage", "Slack/IndexedDB",
                         "Slack/Service Worker/CacheStorage", "Notion/Code Cache", "Notion/GPUCache",
                         "Notion/Service Worker/CacheStorage"])
        let t = target("desktop-app-caches")
        let v = validator(for: t)
        XCTAssertNil(v.validateDeletionPath(appSupport("Slack/Code Cache"), for: t).error)
        XCTAssertNil(v.validateDeletionPath(appSupport("Slack/Service Worker/CacheStorage"), for: t).error)
        for path in ["", "Slack", "Slack/Local Storage", "Slack/IndexedDB", "Slack/Service Worker", "Notion",
                     "Notion/Service Worker/CacheStorage"] {
            XCTAssertNotNil(v.validateDeletionPath(appSupport(path), for: t).error, "\(path) must be blocked")
        }
    }

    func testACleanedAppCacheCanBePutBack() throws {
        // Both folders that identify the app are gone after a clean.
        try fileManager.createDirectory(atPath: appSupport("Slack/Local Storage"), withIntermediateDirectories: true)
        let t = target("desktop-app-caches")
        let v = validator(for: t)
        XCTAssertNil(v.validateRestoreDestination(appSupport("Slack/Code Cache"), for: t).error)
        XCTAssertNotNil(v.validateRestoreDestination(appSupport("Slack/Local Storage/x"), for: t).error)
        XCTAssertNotNil(v.validateRestoreDestination(appSupport("Slack"), for: t).error)
    }

    func testNamedAppCachesStayInsideTheirFolder() throws {
        for id in ["spotify-cache", "zoom-updates"] {
            let t = target(id)
            let v = validator(for: t)
            let root = v.expandPath(t.pathTemplates[0])
            XCTAssertNil(v.validateDeletionPath(root + "/blob.bin", for: t).error)
            XCTAssertNotNil(v.validateDeletionPath((root as NSString).deletingLastPathComponent, for: t).error)
        }
    }

    func testSpotifyDownloadsAreNeverTickedForYou() {
        XCTAssertTrue(target("spotify-cache").needsUserSelection, "The folder also holds songs saved for offline")
    }

    // MARK: - Derived Application Support exemptions

    func testApplicationSupportExemptionsAreDerivedFromTargetTemplates() throws {
        // A brand-new target under Application Support must validate with NO validator
        // edit: the exemption list is derived from the target's own path templates.
        let newApp = CleanupTarget(
            id: "test-newapp-cache",
            displayName: "NewApp Cache",
            level: .safe,
            pathTemplates: ["~/Library/Application Support/NewApp/Cache"],
            category: "App Cache",
            deletesContentsNotDirectory: true
        )
        let v = validator(for: newApp)
        let cache = appSupport("NewApp/Cache")
        XCTAssertNil(v.validateDeletionPath(cache, for: newApp).error,
                     "A registered App Support cache template must be exempt automatically")
        XCTAssertNil(v.validateDeletionPath(cache + "/blob.bin", for: newApp).error,
                     "Children of the derived cache dir must validate too")
        XCTAssertNotNil(v.validateDeletionPath(appSupport("NewApp"), for: newApp).error,
                        "The app's whole folder must stay prohibited")
        XCTAssertNotNil(v.validateDeletionPath(appSupport("NewApp/Local Storage"), for: newApp).error,
                        "Non-cache siblings must stay prohibited")
    }

    func testValidatorWithoutAppSupportTargetsBlocksAllOfApplicationSupport() throws {
        // A validator allowing only a non-App-Support target derives no exemptions,
        // so even a known cache-shaped path under Application Support is prohibited.
        let target = CleanupTargetRegistry.all.first { $0.id == "user-caches" }!
        let v = validator(for: target)
        XCTAssertNotNil(v.validateDeletionPath(appSupport("discord/Cache"), for: target).error,
                        "No exemption may leak in from targets the validator does not allow")
    }

    // MARK: - XDG cache target

    func testXDGCacheTargetBasics() {
        let t = target("xdg-cache")
        XCTAssertEqual(t.level, .developer)
        XCTAssertTrue(t.deletesContentsNotDirectory, "Clears contents, keeps ~/.cache itself")
        XCTAssertEqual(t.comeback, .download)
        XCTAssertEqual(t.pathTemplates, ["~/.cache"])
        XCTAssertTrue(CleanupTargetRegistry.level2.contains { $0.id == "xdg-cache" })
    }

    func testXDGCacheChildValidatesAndHomeRootDoesNot() throws {
        let t = target("xdg-cache")
        let v = validator(for: t)
        let child = tempHome.appendingPathComponent(".cache/pre-commit").path
        XCTAssertNil(v.validateDeletionPath(child, for: t).error, "Children of ~/.cache must validate")
        XCTAssertNotNil(v.validateDeletionPath(tempHome.path, for: t).error, "Home itself must never validate")
        XCTAssertNotNil(v.validateDeletionPath(tempHome.appendingPathComponent("Documents").path, for: t).error,
                        "Prohibited prefixes stay blocked")
    }
}
