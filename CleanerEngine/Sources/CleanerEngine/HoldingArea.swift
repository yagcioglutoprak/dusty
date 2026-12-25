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

    /// Move an item in and return where it is now.
    func park(_ path: String) throws -> String {
        let slot = root + "/" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: slot, withIntermediateDirectories: true)
        let destination = slot + "/" + (path as NSString).lastPathComponent
        do {
            try Self.move(path, to: destination)
            return destination
        } catch {
            rmdir(slot)
            throw error
        }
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
        rmdir((parked as NSString).deletingLastPathComponent)
    }

    /// Delete a parked item for good.
    func remove(_ parked: String) throws {
        guard contains(parked) else { throw SafetyError.pathNotInAllowlist(parked) }
        try Self.forceRemove((parked as NSString).deletingLastPathComponent)
    }

    /// Delete what a previous run left behind when it quit before its undo time ended.
    func removeAll() {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? [] {
            try? Self.forceRemove(root + "/" + name)
        }
    }

    // MARK: - File operations

    private static func move(_ source: String, to destination: String) throws {
        if rename(source, destination) == 0 { return }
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
            if rename(source, destination) == 0 { return }
        }
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(reason),
                      userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(reason))])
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
