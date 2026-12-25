import Foundation

/// Finds the items of each target, without measuring them yet.
struct TargetCollector: @unchecked Sendable {
    /// One item before it is measured.
    struct Candidate: Sendable {
        var path: String
        var displayName: String
        var isSelected: Bool
        var inUseBy: String?
        var keptPaths: [String] = []
        /// Known already, or not a path on disk: nothing to measure.
        var knownBytes: Int64?
        /// Overrides the newest write inside the item.
        var lastUsed: Date?
    }

    struct Collection: Sendable {
        let target: CleanupTarget
        var candidates: [Candidate] = []
        var errors: [String] = []
        var needsFullDiskAccess = false
    }

    let fileManager: FileManager
    let validator: SafetyValidator
    let usage: UsageSnapshot
    let options: CleanerOptions
    let now: Date

    /// Trash younger than this is listed but not ticked, the same 30 days after which
    /// macOS itself offers to empty it.
    static let trashAgeDays = 30

    func collect(_ target: CleanupTarget) -> Collection {
        var collection = Collection(target: target)
        guard !Task.isCancelled else { return collection }
        switch target.action {
        case .simctlDeleteUnavailable: collectUnavailableSimulators(into: &collection)
        case .dockerPrune: collectDocker(into: &collection)
        case .tmutilDeleteSnapshot: collectSnapshots(into: &collection)
        case .simctlDeleteDevice: collectSimulators(into: &collection)
        case .files:
            if target.id == "stale-project-artifacts" {
                collectStaleProjects(into: &collection)
            } else {
                collectFiles(into: &collection)
            }
        }
        return collection
    }

    // MARK: - Files

    private func collectFiles(into collection: inout Collection) {
        let target = collection.target
        let scope = validator.scope(for: target)
        for root in scope.roots {
            guard !Task.isCancelled else { return }
            guard access(root, F_OK) == 0 else { continue }

            var paths: [String]
            if target.respectsLogAgeThreshold {
                paths = logFiles(in: root, olderThan: options.logAgeThresholdDays, denied: &collection.needsFullDiskAccess)
            } else if target.deletesContentsNotDirectory {
                paths = sweep(root, scope: scope, denied: &collection.needsFullDiskAccess)
            } else {
                paths = [root]
            }
            // Items a clean would refuse are left out here, so a number on screen is
            // always a number a clean can deliver.
            paths = paths.filter { path in
                if case .success = validator.validate(path, in: scope) { return true }
                return false
            }
            collection.candidates += paths.map { candidate(for: $0, target: target) }
        }
    }

    /// The direct children of a folder. A child that holds something owned by another
    /// target is opened and its other children are listed instead.
    func sweep(_ folder: String, scope: CleanupScope, denied: inout Bool) -> [String] {
        let names: [String]
        do {
            names = try fileManager.contentsOfDirectory(atPath: folder)
        } catch {
            if (error as? CocoaError)?.code == .fileReadNoPermission { denied = true }
            return []
        }
        var items: [String] = []
        for name in names.sorted() where name != ".DS_Store" {
            let path = folder + "/" + name
            if scope.isOffLimits(path) { continue }
            if scope.holdsOffLimits(path) {
                if fileManager.isRealDirectory(path) { items += sweep(path, scope: scope, denied: &denied) }
            } else {
                items.append(path)
            }
        }
        return items
    }

    private func logFiles(in folder: String, olderThan days: Int, denied: inout Bool) -> [String] {
        let cutoff = now.addingTimeInterval(-Double(days) * 86400)
        guard let entries = TreeMeasurer.list(folder) else {
            if errno == EPERM || errno == EACCES { denied = true }
            return []
        }
        return entries.flatMap { entry -> [String] in
            let path = folder + "/" + entry.name
            switch entry.kind {
            case .file: return entry.modified < cutoff && !entry.name.hasPrefix(".") ? [path] : []
            case .folder: return logFiles(in: path, olderThan: days, denied: &denied)
            case .other: return []
            }
        }
    }

    private func candidate(for path: String, target: CleanupTarget) -> Candidate {
        let (program, kept) = occupancy(of: path, target: target)
        var candidate = Candidate(
            path: path,
            displayName: (path as NSString).lastPathComponent,
            isSelected: !target.needsUserSelection,
            inUseBy: program,
            keptPaths: kept
        )
        switch target.id {
        case "empty-trash":
            let arrival = InstallerFiles.arrival(of: path)
            let cutoff = now.addingTimeInterval(-Double(Self.trashAgeDays) * 86400)
            candidate.isSelected = arrival.map { $0 < cutoff } ?? false
            candidate.lastUsed = arrival
        case "downloads-installers":
            candidate.lastUsed = InstallerFiles.arrival(of: path)
        case "desktop-app-caches":
            let app = ChromiumAppCaches.appFolder(of: path, in: validator.expandPath("~/Library/Application Support"))
            candidate.displayName = (app as NSString).lastPathComponent + ": " + candidate.displayName
        default:
            break
        }
        return candidate
    }

    // MARK: - In use

    /// The program that keeps an item busy, or the parts of it a program uses when the
    /// rest can still go.
    func occupancy(of path: String, target: CleanupTarget) -> (program: String?, kept: [String]) {
        if let id = target.requiresAppBundleID, let app = usage.runningApp(bundleID: id) {
            return (app, [])
        }
        // A cache folder carries its app's identifier. The app may not have a file open
        // in there this second, but it will.
        if let app = usage.runningApp(bundleID: (path as NSString).lastPathComponent) {
            return (app, [])
        }
        var real = Paths.resolved(path)
        if target.id == "desktop-app-caches" {
            real = ChromiumAppCaches.appFolder(
                of: real, in: Paths.resolved(validator.expandPath("~/Library/Application Support")))
        }
        guard let program = usage.program(using: real) else { return (nil, []) }
        guard target.inUseDepth > 1, fileManager.isRealDirectory(path) else { return (program, []) }

        let busy = usage.busyParts(of: real, depth: target.inUseDepth - 1)
        guard !busy.contains(real) else { return (program, []) }
        return (nil, busy.map { path + $0.dropFirst(real.count) })
    }

    // MARK: - Projects

    private func collectStaleProjects(into collection: inout Collection) {
        let roots = collection.target.pathTemplates.map(validator.expandPath)
        for artifact in StaleProjectScanner.staleArtifacts(scanRoots: roots, fileManager: fileManager, now: now) {
            collection.candidates.append(Candidate(
                path: artifact.path,
                displayName: "\(artifact.projectName)/\(artifact.artifactName)",
                isSelected: false,
                inUseBy: usage.program(using: Paths.resolved(artifact.path)),
                lastUsed: artifact.lastActivity
            ))
        }
    }

    // MARK: - External tools

    private func collectUnavailableSimulators(into collection: inout Collection) {
        let base = validator.expandPath("~/Library/Developer/CoreSimulator/Devices")
        guard fileManager.isRealDirectory(base) else { return }
        let devices = SimulatorHelper.unavailableDeviceUDIDs()
        guard !devices.isEmpty else { return }
        let bytes = SizeCalculator().measure(devices.map { base + "/" + $0 }, policy: .cached)
            .reduce(Int64(0)) { $0 + $1.reclaimableBytes }
        collection.candidates = [Candidate(
            path: "simctl:delete unavailable",
            displayName: L10n.f("simctl.unavailable.count", "Unavailable simulators (%d devices)", devices.count),
            isSelected: true,
            knownBytes: bytes
        )]
    }

    private func collectSimulators(into collection: inout Collection) {
        for root in collection.target.pathTemplates.map(validator.expandPath) {
            for (path, device) in SimulatorHelper.unusedDevices(in: root, fileManager: fileManager) {
                collection.candidates.append(Candidate(
                    path: path,
                    displayName: device.name,
                    isSelected: false,
                    lastUsed: device.lastBooted
                ))
            }
        }
    }

    private func collectDocker(into collection: inout Collection) {
        guard let docker = DockerCLI.path(fileManager: fileManager) else { return }
        let bytes = DockerCLI.reclaimableBytes(docker)
        // Nothing to give back, or Docker is not running: no row either way.
        guard bytes > 0 else { return }
        collection.candidates = [Candidate(
            path: "docker:system prune",
            displayName: L10n.t("docker.prune.item", "Unused images, build cache and stopped containers"),
            isSelected: false,
            knownBytes: bytes
        )]
    }

    private func collectSnapshots(into collection: inout Collection) {
        collection.candidates = TimeMachineSnapshotHelper.listSnapshots().map {
            // tmutil reports no size per snapshot; the gain shows in the free space afterwards.
            Candidate(path: $0.dateToken, displayName: $0.displayName, isSelected: false, knownBytes: 0)
        }
    }
}
