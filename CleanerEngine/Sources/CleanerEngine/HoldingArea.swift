import Darwin
import Foundation

/// Where cleaned items wait while the clean can still be undone.
///
/// Not the Trash: macOS lets an app read the Trash only with Full Disk Access, hundreds
/// of cache folders would bury the user's own files there, and the space would not come
/// back until somebody empties it. This folder is on the same volume as the home folder,
/// so parking an item is one rename, however large it is.
struct HoldingArea: Sendable {
    let root: String

    init(homeDirectory: URL) {
        root = homeDirectory.path + "/Library/Application Support/Dusty/Undo"
    }

    /// Make the folder ahead of time: on a disk without a free block, macOS still moves
    /// files but cannot create a folder any more.
    func prepare() {
        try? FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    }

    /// Move an item in and return where it is now. The name says when it arrived.
    func park(_ path: String) throws -> String {
        let destination = root + "/\(Int(Date().timeIntervalSince1970))-" + UUID().uuidString
        if !FileManager.default.fileExists(atPath: root) {
            try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        }
        try Self.move(path, to: destination)
        return destination
    }

    func contains(_ path: String) -> Bool {
        let standardized = Paths.standardized(path)
        return standardized.hasPrefix(root + "/") && !standardized.split(separator: "/").contains("..")
    }

    func restore(_ parked: String, to original: String) throws {
        // rename(2) would replace an existing file without asking. Whatever the app
        // created in the meantime is newer than what is being put back.
        guard access(original, F_OK) != 0 else {
            throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: original])
        }
        try Self.move(parked, to: original)
    }

    /// Give an item that could not go back its own name again and return its new place.
    func rename(_ parked: String, toNameOf original: String) throws -> String {
        let folder = parked + "-named"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let destination = folder + "/" + (original as NSString).lastPathComponent
        try Self.move(parked, to: destination)
        return destination
    }

    /// Delete a parked item for good.
    func remove(_ parked: String) throws {
        guard contains(parked) else { throw SafetyError.pathNotInAllowlist(parked) }
        do {
            try Self.forceRemove(parked)
        } catch {
            // A locked file inside. The clean was confirmed and its undo time is over, so
            // the lock would only keep the space taken by a file nobody can find.
            Self.unlock(parked)
            try Self.forceRemove(parked)
        }
    }

    /// Delete what a previous run left behind when it quit before its undo time ended.
    /// Younger items may belong to another copy of Dusty that can still undo them.
    func removeLeftovers(olderThan age: TimeInterval, now: Date = Date()) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? [] {
            if let arrived = name.split(separator: "-").first.flatMap({ TimeInterval($0) }),
               abs(now.timeIntervalSince1970 - arrived) < age { continue }
            try? remove(root + "/" + name)
        }
    }

    // MARK: - File operations

    private static func move(_ source: String, to destination: String) throws {
        if Darwin.rename(source, destination) == 0 { return }
        let reason = errno
        // Moving a folder rewrites its "..", which needs write permission on the folder
        // itself. Package stores such as Go's are read-only.
        var info = stat()
        if reason == EACCES, lstat(source, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
           chmod(source, info.st_mode | S_IRWXU) == 0 {
            defer {
                chmod(source, info.st_mode)
                chmod(destination, info.st_mode)
            }
            if Darwin.rename(source, destination) == 0 { return }
        }
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(reason),
                      userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(reason))])
    }

    static func isOutOfSpace(_ error: Error) -> Bool {
        let error = error as NSError
        if error.domain == NSPOSIXErrorDomain { return [ENOSPC, EDQUOT].contains(Int32(error.code)) }
        if error.domain == NSCocoaErrorDomain, error.code == NSFileWriteOutOfSpaceError { return true }
        return (error.userInfo[NSUnderlyingErrorKey] as? Error).map(isOutOfSpace) ?? false
    }

    /// Take the "Locked" tick of the Finder off everything in a tree.
    private static func unlock(_ path: String) {
        var info = stat()
        guard lstat(path, &info) == 0 else { return }
        let locks = UInt32(UF_IMMUTABLE | UF_APPEND)
        if info.st_flags & locks != 0 { lchflags(path, info.st_flags & ~locks) }
        guard info.st_mode & S_IFMT == S_IFDIR else { return }
        for name in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] { unlock(path + "/" + name) }
    }

    /// Delete a tree, read-only folders included.
    static func forceRemove(_ path: String) throws {
        let fileManager = FileManager.default
        do {
            try fileManager.removeItem(atPath: path)
        } catch {
            guard fileManager.isRealDirectory(path) else { throw error }
            var folders = [path]
            while let folder = folders.popLast() {
                chmod(folder, S_IRWXU)
                for entry in TreeMeasurer.list(folder) ?? [] where entry.kind == .folder {
                    folders.append(folder + "/" + entry.name)
                }
            }
            try fileManager.removeItem(atPath: path)
        }
    }
}
