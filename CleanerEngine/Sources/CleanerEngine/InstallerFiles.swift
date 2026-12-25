import Foundation

/// Installers left in the Downloads folder.
enum InstallerFiles {
    /// `.xip` is how Apple ships Xcode. `.iso` and `.zip` are left out: those are as
    /// often somebody's own files.
    static let extensions: Set<String> = ["dmg", "pkg", "mpkg", "xip"]
    static let minimumAgeDays = 30

    static func old(in folder: String, fileManager: FileManager, now: Date = Date()) -> [String] {
        let cutoff = now.addingTimeInterval(-Double(minimumAgeDays) * 86400)
        return ((try? fileManager.contentsOfDirectory(atPath: folder)) ?? [])
            .filter { extensions.contains(($0 as NSString).pathExtension.lowercased()) }
            .map { folder + "/" + $0 }
            .filter { path in arrival(of: path).map { $0 < cutoff } ?? false }
            .sorted()
    }

    /// When the file came to this folder. The modification date alone can be the day the
    /// vendor built the installer, which makes a file from this morning look a year old.
    static func arrival(of path: String) -> Date? {
        let values = try? URL(fileURLWithPath: path)
            .resourceValues(forKeys: [.contentModificationDateKey, .addedToDirectoryDateKey])
        return [values?.contentModificationDate, values?.addedToDirectoryDate].compactMap { $0 }.max()
    }
}
