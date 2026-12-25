import Foundation

/// Finds the caches of desktop apps built on Chromium, by the folders Chromium creates.
///
/// Slack, Discord, VS Code, Claude, Postman, Figma and most other cross-platform apps
/// keep their data in one folder under Application Support, with the caches beside the
/// real data. An app counts only when both `Code Cache` and `GPUCache` are there, which
/// nothing but Chromium writes, and only folders from the fixed list below are offered.
enum ChromiumAppCaches {
    /// Folders Chromium itself fills again. `Local Storage`, `IndexedDB`, `Cookies`,
    /// `Partitions` and the rest of the app's folder hold data and are never listed.
    static let cacheNames = [
        "Cache", "Code Cache", "GPUCache", "CachedData",
        "DawnCache", "DawnGraphiteCache", "DawnWebGPUCache", "GrShaderCache", "ShaderCache",
    ]

    /// Apps known to refill their service worker cache on their own. For any other app
    /// that folder can hold what it needs to work offline.
    private static let refillsServiceWorkerCache: Set<String> = ["slack", "discord"]
    private static let serviceWorkerCache = "Service Worker/CacheStorage"

    static func cacheFolders(in applicationSupport: String, fileManager: FileManager) -> [String] {
        appFolders(in: applicationSupport, fileManager: fileManager)
            .filter { app in
                ["Code Cache", "GPUCache"].allSatisfy { fileManager.isRealDirectory(app + "/" + $0) }
            }
            .flatMap { app in possibleFolders(in: app).filter { fileManager.isRealDirectory($0) } }
    }

    /// Where a cleaned cache may be put back. The marker folders may be gone by then, so
    /// this names the same fixed folders for every app without looking for them.
    static func restorableFolders(in applicationSupport: String, fileManager: FileManager) -> [String] {
        appFolders(in: applicationSupport, fileManager: fileManager).flatMap(possibleFolders)
    }

    /// `~/Library/Application Support/Slack/Code Cache` -> `~/Library/Application Support/Slack`
    static func appFolder(of cacheFolder: String, in applicationSupport: String) -> String {
        let name = cacheFolder.dropFirst(applicationSupport.count).split(separator: "/").first ?? ""
        return applicationSupport + "/" + name
    }

    private static func possibleFolders(in app: String) -> [String] {
        var names = cacheNames
        if refillsServiceWorkerCache.contains((app as NSString).lastPathComponent.lowercased()) {
            names.append(serviceWorkerCache)
        }
        return names.map { app + "/" + $0 }
    }

    private static func appFolders(in applicationSupport: String, fileManager: FileManager) -> [String] {
        ((try? fileManager.contentsOfDirectory(atPath: applicationSupport)) ?? [])
            .map { applicationSupport + "/" + $0 }
            .filter { fileManager.isRealDirectory($0) }
            .sorted()
    }
}

extension FileManager {
    /// True for an actual directory, never for a symbolic link to one.
    func isRealDirectory(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }
}
