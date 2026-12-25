import XCTest
@testable import CleanerEngine

/// A throwaway home folder with an engine that only knows that folder.
class TestHomeCase: XCTestCase {
    let fileManager = FileManager.default
    private(set) var home: URL!
    private(set) var log: InMemoryDeletionLogStore!

    override func setUpWithError() throws {
        // Resolved, because the system reports open files by their real location and the
        // temporary folder is behind a link (/var -> /private/var).
        let temporary = (fileManager.temporaryDirectory.path as NSString).resolvingSymlinksInPath
        home = URL(fileURLWithPath: realpath(temporary)).appendingPathComponent("dusty-" + UUID().uuidString)
        try fileManager.createDirectory(at: home, withIntermediateDirectories: true)
        log = InMemoryDeletionLogStore()
    }

    override func tearDownWithError() throws {
        try? HoldingArea.forceRemove(home.path)
    }

    private func realpath(_ path: String) -> String {
        guard let resolved = Darwin.realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    func path(_ relative: String) -> String { home.path + "/" + relative }

    func exists(_ relative: String) -> Bool { fileManager.fileExists(atPath: path(relative)) }

    @discardableResult
    func write(_ relative: String, bytes: Int = 4096, daysOld: Double? = nil) throws -> String {
        let file = path(relative)
        try fileManager.createDirectory(
            atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data((0..<bytes).map { _ in UInt8.random(in: 0...255) }).write(to: URL(fileURLWithPath: file))
        if let daysOld { try age(relative, days: daysOld) }
        return file
    }

    func age(_ relative: String, days: Double) throws {
        try fileManager.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-days * 86400)], ofItemAtPath: path(relative))
    }

    /// Give a whole tree the same age, folders included.
    func ageTree(_ relative: String, days: Double) throws {
        let entries = fileManager.enumerator(atPath: path(relative))?.allObjects as? [String] ?? []
        for entry in entries.reversed() { try age(relative + "/" + entry, days: days) }
        try age(relative, days: days)
    }

    func target(_ id: String) -> CleanupTarget { CleanupTargetRegistry.target(id: id)! }

    func validator(_ targets: [CleanupTarget] = CleanupTargetRegistry.all) -> SafetyValidator {
        SafetyValidator(fileManager: fileManager, homeDirectory: home, bootVolumeURL: home, allowedTargets: targets)
    }

    func engine(usage: UsageSnapshot = .none) -> CleanerEngine {
        engine { usage }
    }

    func engine(usage: @escaping @Sendable () -> UsageSnapshot) -> CleanerEngine {
        CleanerEngine(
            fileManager: fileManager, validator: validator(), sizeCalculator: SizeCalculator(),
            deletionLog: log, homeDirectory: home, usage: usage, asksOtherTools: false)
    }

    func usage(_ open: [String: String] = [:], apps: [String: String] = [:]) -> UsageSnapshot {
        UsageSnapshot(
            claims: open.map { UsageSnapshot.Claim(path: path($0.key), program: $0.value) }, runningApps: apps)
    }
}
