import XCTest
@testable import CleanerEngine

final class CleaningAuditTests: XCTestCase {
    var fm: FileManager!
    var tempHome: URL!

    override func setUpWithError() throws {
        fm = FileManager.default
        tempHome = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: tempHome, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: tempHome)
    }

    func testSizeCountsHiddenFiles() throws {
        let dir = tempHome.appendingPathComponent("cache", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(repeating: 0xAB, count: 4096).write(to: dir.appendingPathComponent(".hidden"))

        // Before the fix this returned 0 because hidden files were skipped.
        XCTAssertGreaterThan(SizeCalculator().reclaimableSize(at: dir.path), 0)
    }

    func testOldInstallersFilteredByAge() throws {
        let downloads = tempHome.appendingPathComponent("Downloads", isDirectory: true)
        try fm.createDirectory(at: downloads, withIntermediateDirectories: true)

        let old = downloads.appendingPathComponent("old.dmg")
        let recent = downloads.appendingPathComponent("recent.dmg")
        try Data(count: 16).write(to: old)
        try Data(count: 16).write(to: recent)

        // Both files came to this folder just now, so two months from now both are old.
        let later = Date().addingTimeInterval(60 * 86400)
        XCTAssertEqual(InstallerFiles.old(in: downloads.path, fileManager: fm, now: later), [old.path, recent.path])

        // The vendor built one of them a year ago. It still arrived today.
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-365 * 86400)], ofItemAtPath: old.path)
        XCTAssertEqual(InstallerFiles.old(in: downloads.path, fileManager: fm), [])
    }

    func testOnlyInstallersAreListed() throws {
        let downloads = tempHome.appendingPathComponent("Downloads", isDirectory: true)
        try fm.createDirectory(at: downloads, withIntermediateDirectories: true)
        for name in ["Xcode_27.xip", "app.pkg", "photos.zip", "windows.iso", "thesis.pdf"] {
            try Data(count: 16).write(to: downloads.appendingPathComponent(name))
        }
        let later = Date().addingTimeInterval(60 * 86400)
        XCTAssertEqual(
            InstallerFiles.old(in: downloads.path, fileManager: fm, now: later).map { ($0 as NSString).lastPathComponent },
            ["Xcode_27.xip", "app.pkg"])
    }
}
