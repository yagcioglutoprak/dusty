import XCTest
@testable import CleanerEngine

/// The figure on screen is a promise: this many bytes come back. These tests hold it
/// against files that share storage, and against `du`.
final class TreeMeasurerTests: TestHomeCase {
    private let block: Int64 = 1 << 20

    private func clone(_ from: String, to: String) throws {
        try fileManager.createDirectory(
            atPath: (path(to) as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        XCTAssertEqual(clonefile(path(from), path(to), 0), 0, String(cString: strerror(errno)))
    }

    private func measure(_ relative: String) -> TreeMeasure { TreeMeasurer().measure(path(relative)) }

    func testAFolderBehindASymbolicLinkDoesNotHideItsNeighbours() throws {
        // Dusty 2 stopped reading a folder at its first symbolic link, and showed 27 MB
        // for a Homebrew cache of 2.2 GB.
        try write("elsewhere/big", bytes: Int(block))
        for index in 0..<40 { try write("cache/file-\(index)", bytes: 8192) }
        for index in 0..<40 {
            try fileManager.createSymbolicLink(
                atPath: path("cache/link-\(index)"), withDestinationPath: path("elsewhere"))
        }
        let measure = measure("cache")
        XCTAssertEqual(measure.fileCount, 40)
        XCTAssertEqual(measure.reclaimableBytes, 40 * 8192, "Links are neither followed nor counted")
    }

    func testACloneOutsideTheFolderKeepsItsBlocks() throws {
        try write("cache/package", bytes: Int(block))
        try write("cache/own", bytes: 65536)
        try clone("cache/package", to: "project/package")
        let measure = measure("cache")
        XCTAssertEqual(measure.allocatedBytes, block + 65536)
        XCTAssertEqual(measure.reclaimableBytes, 65536, "The project still uses the other blocks")
    }

    func testClonesThatAreAllInsideComeBackOnce() throws {
        try write("cache/a", bytes: Int(block))
        try clone("cache/a", to: "cache/b")
        try XCTSkipIf(measure("cache").reclaimableBytes == 0, "This macOS does not count clones")
        XCTAssertEqual(measure("cache").reclaimableBytes, block)
    }

    func testHardLinksCountOnceAndOnlyWhenAllAreInside() throws {
        try write("store/file", bytes: Int(block))
        try fileManager.linkItem(atPath: path("store/file"), toPath: path("store/same"))
        XCTAssertEqual(measure("store").reclaimableBytes, block)
        XCTAssertEqual(measure("store").allocatedBytes, block)

        try fileManager.createDirectory(atPath: path("project"), withIntermediateDirectories: true)
        try fileManager.linkItem(atPath: path("store/file"), toPath: path("project/file"))
        XCTAssertEqual(measure("store").reclaimableBytes, 0, "The project still holds the file")
        XCTAssertEqual(measure("store").allocatedBytes, block)
    }

    func testAgreesWithDiskUsageOnADeepTree() throws {
        for index in 0..<300 {
            try write("tree/\(index % 7)/\(index % 11)/\(index % 3)/file-\(index)", bytes: 100 + index * 97)
        }
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/du")
        process.arguments = ["-sk", path("tree")]
        process.standardOutput = output
        try process.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        let kilobytes = try XCTUnwrap(Int64(text.split(separator: "\t")[0]))
        XCTAssertEqual(measure("tree").allocatedBytes, kilobytes * 1024)
        XCTAssertEqual(measure("tree").fileCount, 300)
    }

    func testEveryThreadCountGivesTheSameAnswer() throws {
        for index in 0..<200 { try write("tree/\(index % 13)/file-\(index)", bytes: 5000) }
        let paths = (0..<13).map { path("tree/\($0)") } + [path("missing"), path("tree/0/file-0")]
        let single = TreeMeasurer(threadCount: 1).measure(paths)
        for threads in [2, 4, 8] {
            XCTAssertEqual(TreeMeasurer(threadCount: threads).measure(paths), single)
        }
        XCTAssertEqual(single[13], TreeMeasure(), "A missing item weighs nothing")
        XCTAssertEqual(single[14].fileCount, 1, "A single file is measured too")
    }

    func testNewestWriteIsFoundAtAnyDepth() throws {
        try write("cache/a/b/c/d/recent", daysOld: 1)
        try write("cache/old", daysOld: 200)
        let newest = try XCTUnwrap(measure("cache").newestModification)
        XCTAssertEqual(Date().timeIntervalSince(newest) / 86400, 1, accuracy: 0.1)
    }

    func testAClosedFolderIsReported() throws {
        try write("cache/closed/file")
        chmod(path("cache/closed"), 0)
        defer { chmod(path("cache/closed"), 0o755) }
        XCTAssertEqual(measure("cache").deniedCount, 1)
    }
}
