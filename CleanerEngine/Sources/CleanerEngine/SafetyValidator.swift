import Foundation
import Darwin

public enum SafetyError: Error, Equatable, Sendable {
    case pathNotInAllowlist(String)
    case prohibitedPath(String)
    case symlinkRefusal(String)
    case outsideBootVolume(String)
    case pathTraversal(String)
    case invalidPath(String)
    case inUse(String, by: String)
    /// The list of running programs could not be read, so nothing counts as free.
    case cannotTellWhatIsInUse
}

/// Where one target may delete, worked out once and used for a whole scan or clean.
public struct CleanupScope: Sendable {
    public let target: CleanupTarget
    /// Folders (or single items) the target may clean.
    public let roots: [String]
    /// Folders inside those roots that belong to another target or must stay.
    let offLimits: [String]
    /// Volumes mounted somewhere below the home folder or the roots.
    let mountPoints: [String]

    /// `path` is off limits, or lies inside something that is.
    func isOffLimits(_ path: String) -> Bool {
        offLimits.contains { Self.path(path, isInside: $0) }
    }

    /// Deleting `path` would take something off limits with it.
    func holdsOffLimits(_ path: String) -> Bool {
        offLimits.contains { Self.path($0, isInside: path) }
    }

    /// Case-insensitive because the default macOS volume is: `~/.cache/HuggingFace` is
    /// the same folder.
    static func path(_ path: String, isInside root: String) -> Bool {
        guard path.count >= root.count else { return false }
        let path = path.lowercased()
        let root = root.lowercased()
        return path == root || path.hasPrefix(root + "/")
    }
}

/// Enforces the allowlist model and safety rules. All deletion paths must pass validation here.
///
/// `@unchecked Sendable`: all stored state is immutable (`let`); the only reference type is
/// `FileManager`, used for delegate-free, concurrency-safe queries, so it is safe to share.
public struct SafetyValidator: @unchecked Sendable {
    private let fileManager: FileManager
    private let homeDirectory: URL
    private let bootVolumeURL: URL
    private let allowedTargets: [CleanupTarget]
    private let allowedTargetIDs: Set<String>

    public init(
        fileManager: FileManager = .default,
        homeDirectory: URL? = nil,
        bootVolumeURL: URL? = nil,
        allowedTargets: [CleanupTarget] = CleanupTargetRegistry.all
    ) {
        self.fileManager = fileManager
        self.homeDirectory = homeDirectory ?? fileManager.homeDirectoryForCurrentUser
        // Use the data volume containing the home directory (not the read-only system volume at "/").
        self.bootVolumeURL = bootVolumeURL ?? self.homeDirectory
        self.allowedTargets = allowedTargets
        self.allowedTargetIDs = Set(allowedTargets.map(\.id))
    }

    /// Paths that must NEVER be touched, even as prefixes.
    public static let prohibitedPrefixes: [String] = [
        "Documents",
        "Desktop",
        "Pictures",
        "Photos Library.photoslibrary",
        "Music",
        "Movies",
        "Mail",
        "Library/Mail",
        "Library/Messages",
        "Library/Mobile Documents", // iCloud Drive
        "Library/CloudStorage",
        "Library/Keychains",
        "Mobile Documents",
        "Keychains",
        // Shell history is user data, not cache, even though other cleaners clear it.
        ".zsh_history",
        ".bash_history",
        ".zsh_sessions",
    ]

    // MARK: - Paths

    public func expandPath(_ template: String) -> String {
        if template.hasPrefix("~/") {
            return (homeDirectory.path as NSString).appendingPathComponent(String(template.dropFirst(2)))
        }
        if template == "~" {
            return homeDirectory.path
        }
        return template
    }

    /// Every existing folder a template with `*` stands for. A template without one is
    /// returned as it is, whether or not the folder exists.
    func expandPattern(_ template: String, matchingFiles: Bool = false) -> [String] {
        let path = expandPath(template)
        guard path.contains("*") else { return [path] }
        var matches = [""]
        let components = path.split(separator: "/").map(String.init)
        for (index, component) in components.enumerated() {
            let mayBeFile = matchingFiles && index == components.count - 1
            matches = matches.flatMap { parent -> [String] in
                guard component.contains("*") else { return [parent + "/" + component] }
                let names = (try? fileManager.contentsOfDirectory(atPath: parent)) ?? []
                return names
                    .filter { !$0.hasPrefix(".") && fnmatch(component, $0, 0) == 0 }
                    .map { parent + "/" + $0 }
                    .filter { mayBeFile || fileManager.isRealDirectory($0) }
            }
        }
        return matches.filter { fileManager.fileExists(atPath: $0) }.sorted()
    }

    public func resolveAllowlistedPaths(for target: CleanupTarget) -> [String] {
        guard allowedTargetIDs.contains(target.id) else { return [] }
        if target.usesDynamicPaths { return resolveDynamicPaths(for: target) }
        return target.pathTemplates.flatMap { expandPattern($0) }
    }

    // MARK: - Scope

    public func scope(for target: CleanupTarget) -> CleanupScope {
        scope(for: target, roots: resolveAllowlistedPaths(for: target))
    }

    /// Where a cleaned item may be put back. Dynamic targets find their items by looking
    /// at the disk, and an item that was just cleaned is no longer there to find, so they
    /// are checked against the fixed folders the search covers.
    public func restoreScope(for target: CleanupTarget) -> CleanupScope {
        scope(for: target, roots: restoreRoots(for: target))
    }

    private func scope(for target: CleanupTarget, roots: [String]) -> CleanupScope {
        // Two templates can be one folder when ~/.cache is a link to ~/Library/Caches.
        var seen: Set<String> = []
        let roots = roots.map(Paths.standardized).filter { seen.insert(Paths.resolved($0).lowercased()).inserted }

        var inner = CleanupTargetRegistry.protectedSubpaths.flatMap { expandPattern($0, matchingFiles: true) }
        if !target.usesDynamicPaths {
            // The more specific target owns the folder: Homebrew's downloads are Homebrew's,
            // not an app cache.
            for other in allowedTargets where other.id != target.id && !other.usesDynamicPaths {
                inner += other.pathTemplates.flatMap { expandPattern($0) }
            }
        }
        // Compared as written and by real location, so a link hides nothing. Only what lies
        // inside a root counts: the opt-in AI models name folders within the protected ones.
        let realRoots = roots.map(Paths.resolved)
        var offLimits: [String] = []
        for path in inner {
            let real = Paths.resolved(path)
            let isInner = roots.contains { CleanupScope.path(path, isInside: $0) && path.count > $0.count }
                || realRoots.contains { CleanupScope.path(real, isInside: $0) && real.count > $0.count }
            if isInner { offLimits += [path, real] }
        }
        // A link inside a root can point back into the same root under another name.
        for (root, realRoot) in zip(roots, realRoots) where root != realRoot {
            offLimits += offLimits.filter { CleanupScope.path($0, isInside: realRoot) }
                .map { root + $0.dropFirst(realRoot.count) }
        }
        return CleanupScope(
            target: target,
            roots: roots,
            offLimits: Array(Set(offLimits)).sorted(),
            mountPoints: Self.mountPoints()
        )
    }

    /// Static directories a target's deleted items may be restored into. Targets with no
    /// filesystem paths (simctl, docker) return nothing, because there is nothing of
    /// theirs a restore could legitimately recreate.
    public func restoreRoots(for target: CleanupTarget) -> [String] {
        guard allowedTargetIDs.contains(target.id) else { return [] }
        if target.id == "desktop-app-caches" {
            return target.pathTemplates.map(expandPath).flatMap {
                ChromiumAppCaches.restorableFolders(in: $0, fileManager: fileManager)
            }
        }
        return target.pathTemplates.flatMap { expandPattern($0) }
    }

    // MARK: - Validation

    public func validateDeletionPath(_ path: String, for target: CleanupTarget) -> Result<Void, SafetyError> {
        validate(path, in: scope(for: target))
    }

    public func validateRestoreDestination(_ path: String, for target: CleanupTarget) -> Result<Void, SafetyError> {
        validate(path, in: restoreScope(for: target))
    }

    public func isPathAllowlisted(_ path: String, for target: CleanupTarget) -> Bool {
        if case .success = validateDeletionPath(path, for: target) { return true }
        return false
    }

    public func validate(_ path: String, in scope: CleanupScope) -> Result<Void, SafetyError> {
        guard allowedTargetIDs.contains(scope.target.id) else {
            return .failure(.pathNotInAllowlist(path))
        }
        if containsPathTraversal(path) {
            return .failure(.pathTraversal(path))
        }
        let standardized = Paths.standardized(path)
        guard standardized.hasPrefix("/") else {
            return .failure(.invalidPath(path))
        }
        if isSymlink(standardized) {
            return .failure(.symlinkRefusal(standardized))
        }

        let resolved = Paths.resolved(standardized)
        if isProhibited(standardized, resolved: resolved, scope: scope) {
            return .failure(.prohibitedPath(standardized))
        }
        if scope.isOffLimits(standardized) || scope.isOffLimits(resolved) {
            return .failure(.prohibitedPath(standardized))
        }
        // An item that contains a folder of another target would take it along.
        let swallowed = scope.offLimits.contains {
            CleanupScope.path($0, isInside: standardized) && fileManager.fileExists(atPath: $0)
        }
        if swallowed {
            return .failure(.prohibitedPath(standardized))
        }

        guard scope.roots.contains(where: { Self.path(standardized, isInside: $0) }) else {
            return .failure(.pathNotInAllowlist(standardized))
        }
        // Defense in depth against ANCESTOR symlinks. `standardizingPath` does not resolve
        // symlinks, and the check above only looks at the last component, so a symlinked
        // directory anywhere above the leaf (a relocated `~/Library/Caches`) could redirect
        // a delete outside the allowlist. Resolve both sides and require containment again.
        guard scope.roots.contains(where: { Self.path(resolved, isInside: Paths.resolved($0)) }) else {
            return .failure(.symlinkRefusal(standardized))
        }

        if !isOnBootVolume(URL(fileURLWithPath: standardized)) {
            return .failure(.outsideBootVolume(standardized))
        }
        // A disk image or network share mounted inside the item: deleting the folder
        // would empty the volume.
        if scope.mountPoints.contains(where: { Self.path($0, isInside: resolved) }) {
            return .failure(.outsideBootVolume(standardized))
        }
        return .success(())
    }

    // MARK: - Private

    /// The home folders nothing may touch, checked against the path as written and as
    /// resolved. The second pass is the real defense: an allowlist root that is itself a
    /// link into a protected location (`~/Library/Caches/x` -> `~/Documents`) looks
    /// innocent on the surface.
    private func isProhibited(_ path: String, resolved: String, scope: CleanupScope) -> Bool {
        let home = homeDirectory.path
        return prohibits(path, home: home, roots: scope.roots)
            || prohibits(resolved, home: Paths.resolved(home), roots: scope.roots.map(Paths.resolved))
    }

    private func prohibits(_ path: String, home: String, roots: [String]) -> Bool {
        for prefix in Self.prohibitedPrefixes where CleanupScope.path(path, isInside: home + "/" + prefix) {
            return true
        }
        // Application Support holds real data. Only a named cache folder inside an app's
        // folder may be cleaned, never an app's whole folder, whatever the registry says.
        let applicationSupport = home + "/Library/Application Support"
        guard CleanupScope.path(path, isInside: applicationSupport) else { return false }
        return !roots.contains { root in
            CleanupScope.path(path, isInside: root)
                && CleanupScope.path(root, isInside: applicationSupport)
                && root.dropFirst(applicationSupport.count).split(separator: "/").count >= 2
        }
    }

    private static func path(_ path: String, isInside root: String) -> Bool {
        path == root || path.hasPrefix(root + "/")
    }

    private func isSymlink(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFLNK
    }

    private func containsPathTraversal(_ path: String) -> Bool {
        path.split(separator: "/").contains("..")
    }

    public func isOnBootVolume(_ url: URL) -> Bool {
        guard let pathMount = Self.volumeMountPoint(for: url.path),
              let bootMount = Self.volumeMountPoint(for: bootVolumeURL.path) else {
            return url.path.hasPrefix(bootVolumeURL.path)
        }
        return pathMount == bootMount
    }

    private static func volumeMountPoint(for path: String) -> String? {
        var stats = statfs()
        guard statfs(path, &stats) == 0 else { return nil }
        return mountPoint(of: stats)
    }

    private static func mountPoint(of stats: statfs) -> String {
        withUnsafeBytes(of: stats.f_mntonname) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    private static func mountPoints() -> [String] {
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return [] }
        var volumes = Array(repeating: statfs(), count: Int(count) + 8)
        let filled = getfsstat(&volumes, Int32(volumes.count * MemoryLayout<statfs>.stride), MNT_NOWAIT)
        guard filled > 0 else { return [] }
        return volumes.prefix(Int(filled)).map(mountPoint(of:)).filter { $0 != "/" }
    }

    // MARK: - Dynamic targets

    private func resolveDynamicPaths(for target: CleanupTarget) -> [String] {
        let roots = target.pathTemplates.map(expandPath)
        switch target.id {
        case "desktop-app-caches":
            return roots.flatMap { ChromiumAppCaches.cacheFolders(in: $0, fileManager: fileManager) }
        case "xcode-device-support":
            return roots.flatMap { root in
                DeviceSupport.outdated(in: (try? fileManager.contentsOfDirectory(atPath: root)) ?? [])
                    .map { root + "/" + $0 }
            }
        case "xcode-archives":
            return roots.flatMap(archives)
        case "simulator-unavailable":
            return ["simctl:unavailable"]
        case "docker-prune":
            return DockerCLI.path(fileManager: fileManager) == nil ? [] : ["docker:system-prune"]
        case "downloads-installers":
            return roots.flatMap { InstallerFiles.old(in: $0, fileManager: fileManager) }
        case "old-simulators":
            return roots.flatMap {
                SimulatorHelper.unusedDevices(in: $0, fileManager: fileManager).map(\.path)
            }
        case "stale-project-artifacts":
            return StaleProjectScanner.staleArtifacts(scanRoots: roots, fileManager: fileManager).map(\.path)
        default:
            return roots
        }
    }

    /// Individual `.xcarchive` bundles under `Archives/<date>/`.
    private func archives(in root: String) -> [String] {
        ((try? fileManager.contentsOfDirectory(atPath: root)) ?? []).sorted().flatMap { day -> [String] in
            let folder = root + "/" + day
            guard fileManager.isRealDirectory(folder) else { return [] }
            return ((try? fileManager.contentsOfDirectory(atPath: folder)) ?? [])
                .filter { $0.hasSuffix(".xcarchive") }
                .sorted()
                .map { folder + "/" + $0 }
        }
    }
}
