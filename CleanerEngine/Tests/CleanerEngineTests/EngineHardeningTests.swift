import XCTest
@testable import CleanerEngine

/// Regression tests for the safety + correctness hardening:
/// - "Empty Trash" must permanently delete even under Safe-undo (never trash-shuffle).
/// - Ancestor symlinks must not let a delete escape its allowlist root.
/// - Xcode archives enumerate as individual .xcarchive bundles.
/// - Docker size parsing handles the unit variants Docker emits.
final class EngineHardeningTests: XCTestCase {
    var tempHome: URL!
    var fileManager: FileManager!
    var logStore: InMemoryDeletionLogStore!

    override func setUpWithError() throws {
        fileManager = FileManager.default
        tempHome = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: tempHome, withIntermediateDirectories: true)
        logStore = InMemoryDeletionLogStore()
    }

    override func tearDownWithError() throws {
        try? fileManager.removeItem(at: tempHome)
    }

    private func makeEngine(allowing targets: [CleanupTarget]) -> CleanerEngine {
        let validator = SafetyValidator(
            fileManager: fileManager,
            homeDirectory: tempHome,
            bootVolumeURL: tempHome,
            allowedTargets: targets
        )
        return CleanerEngine(
            fileManager: fileManager,
            validator: validator,
            sizeCalculator: SizeCalculator(),
            diskMonitor: DiskSpaceMonitor(fileManager: fileManager),
            deletionLog: logStore,
            homeDirectory: tempHome,
            usage: { .none }
        )
    }

    // MARK: - P0: Empty Trash always permanent

    func testBypassesTrashForcesPermanentDeleteEvenUnderSafeUndo() async throws {
        let options = CleanerOptions(disposal: .undoable(trashIrreplaceable: true))

        let trashTarget = CleanupTarget(
            id: "test-trash",
            displayName: "Test Trash",
            level: .safe,
            pathTemplates: ["~/Library/Caches"],
            category: "Test",
            deletesContentsNotDirectory: true,
            bypassesTrash: true
        )

        let cacheRoot = tempHome.appendingPathComponent("Library/Caches")
        try fileManager.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
        let item = cacheRoot.appendingPathComponent("junk.bin")
        try Data(repeating: 0xCD, count: 2048).write(to: item)

        let resolved = ResolvedPath(path: item.path, displayName: "junk.bin", targetID: trashTarget.id, estimatedBytes: 2048, isSelected: true)
        let engine = makeEngine(allowing: [trashTarget])
        let result = await engine.delete(paths: [resolved], targets: [trashTarget], options: options)

        XCTAssertFalse(fileManager.fileExists(atPath: item.path), "Item must be permanently deleted")
        XCTAssertEqual(result.entries.count, 1)
        XCTAssertFalse(result.entries[0].movedToTrash, "bypassesTrash must override the undo window")
        XCTAssertNil(result.entries[0].trashedPath, "Permanent delete must not record a trashed path")
        XCTAssertGreaterThan(result.bytesFreed, 0)
    }

    // MARK: - P1: Ancestor symlink escape

    func testAncestorSymlinkCannotEscapeAllowlist() throws {
        let target = CleanupTargetRegistry.level1.first { $0.id == "user-caches" }!
        let validator = SafetyValidator(fileManager: fileManager, homeDirectory: tempHome, bootVolumeURL: tempHome, allowedTargets: [target])

        let cacheRoot = tempHome.appendingPathComponent("Library/Caches")
        try fileManager.createDirectory(at: cacheRoot, withIntermediateDirectories: true)

        // Real user data OUTSIDE the allowlist, with a non-symlink leaf inside it.
        let secret = tempHome.appendingPathComponent("secret-data")
        try fileManager.createDirectory(at: secret, withIntermediateDirectories: true)
        let secretFile = secret.appendingPathComponent("passwords.txt")
        try Data("hunter2".utf8).write(to: secretFile)

        // A symlinked ANCESTOR directory inside the cache that points at the secret dir.
        let relocated = cacheRoot.appendingPathComponent("relocated")
        try fileManager.createSymbolicLink(at: relocated, withDestinationURL: secret)

        // The leaf itself is a regular file; only an ancestor is a symlink.
        let candidate = relocated.appendingPathComponent("passwords.txt").path
        let result = validator.validateDeletionPath(candidate, for: target)

        if case .success = result {
            XCTFail("Ancestor symlink must not pass validation (would delete real user data)")
        }
        XCTAssertTrue(fileManager.fileExists(atPath: secretFile.path), "Secret file must be untouched")
    }

    func testAllowlistRootSymlinkedIntoProhibitedAreaIsRefused() throws {
        // The allowlist root is a specific cache subfolder...
        let target = CleanupTarget(
            id: "relocatable-cache",
            displayName: "Relocatable Cache",
            level: .safe,
            pathTemplates: ["~/Library/Caches/relocated"],
            category: "Test",
            deletesContentsNotDirectory: true
        )
        let validator = SafetyValidator(fileManager: fileManager, homeDirectory: tempHome, bootVolumeURL: tempHome, allowedTargets: [target])

        // ...but real user data lives in a PROHIBITED area (~/Documents).
        let documents = tempHome.appendingPathComponent("Documents")
        try fileManager.createDirectory(at: documents, withIntermediateDirectories: true)
        let secretFile = documents.appendingPathComponent("taxes.pdf")
        try Data("private".utf8).write(to: secretFile)

        // The allowlist ROOT ITSELF is a symlink that points into Documents. The
        // surface path stays under Caches (innocent), but it resolves into Documents.
        let cacheRoot = tempHome.appendingPathComponent("Library/Caches")
        try fileManager.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
        let relocated = cacheRoot.appendingPathComponent("relocated")
        try fileManager.createSymbolicLink(at: relocated, withDestinationURL: documents)

        let candidate = relocated.appendingPathComponent("taxes.pdf").path
        let result = validator.validateDeletionPath(candidate, for: target)

        guard case .failure(let error) = result else {
            XCTFail("A path that resolves into a prohibited area must be refused")
            return
        }
        if case .prohibitedPath = error {} else {
            XCTFail("Expected .prohibitedPath, got \(error)")
        }
        XCTAssertTrue(fileManager.fileExists(atPath: secretFile.path), "Protected file must be untouched")
    }

    func testNormalNestedCachePathStillValidates() throws {
        let target = CleanupTargetRegistry.level1.first { $0.id == "user-caches" }!
        let validator = SafetyValidator(fileManager: fileManager, homeDirectory: tempHome, bootVolumeURL: tempHome, allowedTargets: [target])

        let nested = tempHome.appendingPathComponent("Library/Caches/com.app/Sub/file.bin")
        try fileManager.createDirectory(at: nested.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: 16).write(to: nested)

        let result = validator.validateDeletionPath(nested.path, for: target)
        XCTAssertNil(result.error, "A plain nested cache path with no symlinks must still validate")
    }

    // MARK: - xcode-archives per-archive enumeration

    func testArchivesEnumerateIndividually() throws {
        let target = CleanupTargetRegistry.level3.first { $0.id == "xcode-archives" }!
        let validator = SafetyValidator(fileManager: fileManager, homeDirectory: tempHome, bootVolumeURL: tempHome, allowedTargets: [target])

        let archivesBase = tempHome.appendingPathComponent("Library/Developer/Xcode/Archives/2026-01-15")
        try fileManager.createDirectory(at: archivesBase, withIntermediateDirectories: true)
        let a1 = archivesBase.appendingPathComponent("MyApp 1.0.xcarchive")
        let a2 = archivesBase.appendingPathComponent("MyApp 1.1.xcarchive")
        try fileManager.createDirectory(at: a1, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: a2, withIntermediateDirectories: true)
        // A stray non-archive file must be ignored.
        try Data().write(to: archivesBase.appendingPathComponent("notes.txt"))

        let resolved = Set(validator.resolveAllowlistedPaths(for: target))
        XCTAssertTrue(resolved.contains(a1.path))
        XCTAssertTrue(resolved.contains(a2.path))
        XCTAssertEqual(resolved.count, 2, "Only .xcarchive bundles should be enumerated")
    }

    // MARK: - Docker size parsing

    func testDockerVolumesAreNotPromised() {
        // `docker system prune` leaves volumes alone, so their size must not be offered.
        let output = "Images\t1.2GB (40%)\nContainers\t0B (0%)\nLocal Volumes\t9GB (100%)\nBuild Cache\t300MB\n"
        XCTAssertEqual(DockerCLI.parseReclaimable(output), 1_500_000_000)
    }

    func testParseDockerSizeVariants() {
        // Docker prints decimal (go-units) sizes: kB = 1000, GB = 10^9.
        let cases: [(String, Int64?)] = [
            ("0B", 0),
            ("0", 0),
            ("1.2GB", Int64(1.2 * 1e9)),
            ("12.5MB", Int64(12.5 * 1e6)),
            ("512KB", 512_000),
            ("512kB", 512_000),
            ("256B", 256),
            ("  3GB ", 3_000_000_000),
            ("1.082TB", Int64(1.082 * 1e12)),
            ("2PB", 2_000_000_000_000_000),
            // `docker system df --format '{{.Reclaimable}}'` appends a percentage.
            ("591.7MB (4%)", Int64(591.7 * 1e6)),
            ("20.48kB (100%)", 20_480),
            ("0B (0%)", 0),
            ("garbage", nil),
            ("(4%)", nil),
            ("", nil),
        ]
        for (input, expected) in cases {
            XCTAssertEqual(DockerCLI.parseSize(input), expected, "parseDockerSize(\(input))")
        }
    }
}
