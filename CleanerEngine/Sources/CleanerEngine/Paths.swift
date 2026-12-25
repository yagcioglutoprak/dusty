import Darwin
import Foundation

/// Path handling with one spelling per place.
///
/// `NSString`'s helpers drop a leading `/private`, while the system reports open files
/// and mounted volumes with it. Safety checks compare those with each other, so they use
/// these instead.
enum Paths {
    /// Remove empty and `.` components. Leaves `..` alone: callers refuse those.
    static func standardized(_ path: String) -> String {
        guard path.hasPrefix("/") else { return path }
        return "/" + path.split(separator: "/").filter { $0 != "." }.joined(separator: "/")
    }

    /// The real location, with every symbolic link resolved. A part that does not exist
    /// is kept as it is written, below the real location of its closest existing parent.
    static func resolved(_ path: String) -> String {
        var existing = standardized(path)
        var missing: [String] = []
        while existing != "/", !existing.isEmpty {
            if let real = realpath(existing, nil) {
                defer { free(real) }
                let base = String(cString: real)
                return ([base == "/" ? "" : base] + missing).joined(separator: "/")
            }
            missing.insert((existing as NSString).lastPathComponent, at: 0)
            existing = (existing as NSString).deletingLastPathComponent
        }
        return standardized(path)
    }
}
