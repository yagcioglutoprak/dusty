import Foundation

/// The cleanup engine: finds, measures, deletes, and takes it back. No UI code.
///
/// `@unchecked Sendable`: every stored dependency is immutable (`let`) and itself
/// thread-safe. The only reference type reachable is `FileManager`, used without a
/// delegate, so the engine is safe to share across tasks.
public final class CleanerEngine: @unchecked Sendable {
    private let fileManager: FileManager
    private let validator: SafetyValidator
    private let sizeCalculator: SizeCalculator
    private let diskMonitor: DiskSpaceMonitor
    private let deletionLog: DeletionLogStore
    private let homeDirectory: URL
    private let holdingArea: HoldingArea
    private let takeUsage: @Sendable () -> UsageSnapshot
    private let asksOtherTools: Bool

    /// Seconds before a clean asks again which files are in use.
    private let usageLifetime: TimeInterval

    /// Targets looked up at once. Some of them wait for `simctl` or Docker.
    private let maxConcurrentTargets = 6

    public init(
        fileManager: FileManager = .default,
        validator: SafetyValidator? = nil,
        sizeCalculator: SizeCalculator? = nil,
        diskMonitor: DiskSpaceMonitor? = nil,
        deletionLog: DeletionLogStore? = nil,
        homeDirectory: URL? = nil,
        usage: (@Sendable () -> UsageSnapshot)? = nil,
        usageLifetime: TimeInterval = 2,
        asksOtherTools: Bool = true
    ) {
        let home = homeDirectory ?? fileManager.homeDirectoryForCurrentUser
        self.fileManager = fileManager
        self.homeDirectory = home
        self.validator = validator ?? SafetyValidator(fileManager: fileManager, homeDirectory: homeDirectory)
        // The default calculator remembers sizes, so a background scan can skip folders
        // that did not change. Injected calculators decide for themselves.
        self.sizeCalculator = sizeCalculator ?? SizeCalculator(cache: SizeCache())
        self.diskMonitor = diskMonitor ?? DiskSpaceMonitor(fileManager: fileManager)
        self.deletionLog = deletionLog ?? FileDeletionLogStore(fileManager: fileManager)
        self.holdingArea = HoldingArea(homeDirectory: home)
        self.asksOtherTools = asksOtherTools
        self.usageLifetime = usageLifetime
        self.takeUsage = usage ?? { UsageSnapshot.take(home: home.path) }
    }

    public var logFileURL: URL { deletionLog.logFileURL }

    // MARK: - Scan

    /// Find every item first, then measure them all together. Measuring dominates, and
    /// one shared pool of threads keeps busy however unevenly the space is spread.
    public func scan(
        levels: Set<CleanupLevel> = Set(CleanupLevel.allCases),
        options: CleanerOptions = CleanerOptions(),
        sizingPolicy: SizeCachePolicy = .fresh,
        progress: ScanProgressHandler? = nil
    ) async -> FullScanResult {
        let targets = CleanupTargetRegistry.all.filter { levels.contains($0.level) }
        // Docker, tmutil and simctl can take seconds to answer, and there is nothing to
        // measure afterwards. They run beside the measuring, not before it.
        let commands = asksOtherTools ? targets.filter(\.action.isExternalCommand) : []
        let collector = TargetCollector(
            fileManager: fileManager, validator: validator, usage: takeUsage(), options: options, now: Date())

        async let commandCollections = runBounded(commands, maxConcurrent: commands.count) { collector.collect($0) }

        let collections = await runBounded(
            targets.filter { !$0.action.isExternalCommand }, maxConcurrent: maxConcurrentTargets
        ) { target in
            progress?(ScanProgress(completed: 0, total: 0, currentTargetName: target.localizedName))
            return collector.collect(target)
        }

        let cancellation = CancellationFlag()
        let measured = await withTaskCancellationHandler {
            await Task.detached(priority: sizingPolicy == .cached ? .utility : .userInitiated) { [self] in
                measure(collections, policy: sizingPolicy, cancellation: cancellation, progress: progress)
            }.value
        } onCancel: {
            cancellation.cancel()
        }
        let results = measured + measure(
            await commandCollections, policy: sizingPolicy, cancellation: cancellation, progress: nil)

        var levelResults: [CleanupLevel: LevelScanResult] = [:]
        for level in levels {
            // In registry order, whatever finished first.
            levelResults[level] = LevelScanResult(level: level, targetResults: targets.compactMap { target in
                target.level == level ? results.first { $0.target.id == target.id } : nil
            })
        }
        return FullScanResult(levelResults: levelResults)
    }

    /// One target on its own, for tests.
    func scanTarget(_ target: CleanupTarget, options: CleanerOptions = CleanerOptions()) async -> TargetScanResult {
        let collector = TargetCollector(
            fileManager: fileManager, validator: validator, usage: takeUsage(), options: options, now: Date())
        return measure([collector.collect(target)], policy: .fresh, cancellation: CancellationFlag(), progress: nil)[0]
    }

    private func measure(
        _ collections: [TargetCollector.Collection],
        policy: SizeCachePolicy,
        cancellation: CancellationFlag,
        progress: ScanProgressHandler?
    ) -> [TargetScanResult] {
        guard !cancellation.isCancelled else {
            return collections.map { TargetScanResult(target: $0.target, resolvedPaths: []) }
        }
        let items = collections.flatMap { collection in
            collection.candidates.filter { $0.knownBytes == nil }.map { ($0.path, collection.target.localizedName) }
        }
        let counter = ProgressCounter(total: items.count)
        var measures = sizeCalculator.measure(
            items.map(\.0), policy: policy, isCancelled: { cancellation.isCancelled }
        ) { index, measure in
            guard let progress else { return }
            let (completed, bytes) = counter.add(measure.reclaimableBytes)
            progress(ScanProgress(
                completed: completed, total: counter.total, bytesFound: bytes, currentTargetName: items[index].1))
        }[...]
        guard !cancellation.isCancelled else {
            return collections.map { TargetScanResult(target: $0.target, resolvedPaths: []) }
        }

        return collections.map { collection in
            var needsFullDiskAccess = collection.needsFullDiskAccess
            let resolved = collection.candidates.compactMap { candidate -> ResolvedPath? in
                if let bytes = candidate.knownBytes {
                    return resolvedPath(candidate, target: collection.target, bytes: bytes, onDisk: bytes, newest: nil)
                }
                let measure = measures.removeFirst()
                if measure.deniedCount > 0 {
                    needsFullDiskAccess = true
                    // Closed to Dusty altogether: it could neither say what is inside nor
                    // delete it.
                    if measure.fileCount == 0 { return nil }
                }
                var bytes = measure.reclaimableBytes
                var onDisk = measure.allocatedBytes
                if !candidate.keptPaths.isEmpty {
                    for kept in sizeCalculator.measure(candidate.keptPaths, policy: policy) {
                        bytes -= kept.reclaimableBytes
                        onDisk -= kept.allocatedBytes
                    }
                }
                return resolvedPath(
                    candidate, target: collection.target,
                    bytes: max(0, bytes), onDisk: max(0, onDisk), newest: measure.newestModification)
            }
            return TargetScanResult(
                target: collection.target,
                resolvedPaths: resolved,
                scanErrors: collection.errors,
                needsFullDiskAccess: needsFullDiskAccess
            )
        }
    }

    private func resolvedPath(
        _ candidate: TargetCollector.Candidate, target: CleanupTarget,
        bytes: Int64, onDisk: Int64, newest: Date?
    ) -> ResolvedPath {
        ResolvedPath(
            path: candidate.path,
            displayName: candidate.displayName,
            targetID: target.id,
            estimatedBytes: bytes,
            onDiskBytes: onDisk,
            isSelected: candidate.isSelected,
            lastModified: candidate.lastUsed ?? newest,
            inUseBy: candidate.inUseBy,
            keptPaths: candidate.keptPaths,
            isUnknown: candidate.isUnknown
        )
    }

    /// The same scan with a new answer to "who is using this", for when an app was quit
    /// or opened since. Takes a fraction of a second; nothing is measured again.
    public func refreshingUsage(of scan: FullScanResult) async -> FullScanResult {
        await Task.detached(priority: .userInitiated) { [self] in
            let collector = TargetCollector(
                fileManager: fileManager, validator: validator, usage: takeUsage(),
                options: CleanerOptions(), now: Date())
            var levels = scan.levelResults
            for (level, result) in levels {
                var targets = result.targetResults
                for t in targets.indices where !targets[t].target.action.isExternalCommand {
                    for p in targets[t].resolvedPaths.indices {
                        let path = targets[t].resolvedPaths[p]
                        let (program, _) = collector.occupancy(of: path.path, target: targets[t].target)
                        targets[t].resolvedPaths[p].inUseBy = program
                    }
                }
                levels[level] = LevelScanResult(level: level, targetResults: targets)
            }
            return FullScanResult(levelResults: levels, scannedAt: scan.scannedAt)
        }.value
    }

    // MARK: - Delete

    public func delete(
        paths: [ResolvedPath],
        targets: [CleanupTarget],
        options: CleanerOptions
    ) async -> DeletionResult {
        await Task.detached(priority: .userInitiated) { [self] in
            deleteSync(paths: paths, targets: targets, options: options)
        }.value
    }

    private func deleteSync(
        paths: [ResolvedPath],
        targets: [CleanupTarget],
        options: CleanerOptions
    ) -> DeletionResult {
        var scopes: [String: CleanupScope] = [:]
        for target in targets where !target.action.isExternalCommand && scopes[target.id] == nil {
            scopes[target.id] = validator.scope(for: target)
        }
        let targetsByID = Dictionary(targets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Asked again now, not taken from the scan: minutes may have passed, and an app
        // may have started in between.
        func currentCollector() -> TargetCollector {
            TargetCollector(
                fileManager: fileManager, validator: validator, usage: takeUsage(), options: options, now: Date())
        }
        var collector = currentCollector()
        var checkedAt = Date()

        var entries: [DeletionEntry] = []
        var skipped: [(String, String)] = []
        var withoutRoom: [String] = []
        let freeBefore = diskMonitor.availableCapacityBytes()

        // The folder a target sweeps stays, only what is in it goes. Neither the app nor
        // the command line asks for the folder itself, but a caller that does must not
        // lose ~/Library/Caches, or the model stores in ~/.cache.
        let items = paths.flatMap { item -> [ResolvedPath] in
            guard let scope = scopes[item.targetID], scope.target.deletesContentsNotDirectory,
                  scope.roots.contains(Paths.standardized(item.path)) else { return [item] }
            var denied = false
            return collector.sweep(item.path, scope: scope, denied: &denied).map {
                ResolvedPath(path: $0, displayName: ($0 as NSString).lastPathComponent, targetID: item.targetID)
            }
        }

        for item in items {
            guard let target = targetsByID[item.targetID] else {
                skipped.append((item.path, "Unknown target"))
                continue
            }
            do {
                if target.action.isExternalCommand {
                    let entry = try runCommand(target.action, item: item, dryRun: options.dryRun)
                    entries.append(entry)
                    try? deletionLog.append(entry)
                    continue
                }
                guard let scope = scopes[target.id] else { throw SafetyError.pathNotInAllowlist(item.path) }
                try validator.validate(item.path, in: scope).get()
                // Deleting one large store takes minutes, long enough to open an app.
                if Date().timeIntervalSince(checkedAt) > usageLifetime {
                    collector = currentCollector()
                    checkedAt = Date()
                }
                guard collector.usage.isReliable else { throw SafetyError.cannotTellWhatIsInUse }
                let (program, busy) = collector.occupancy(of: item.path, target: target)
                if let program { throw SafetyError.inUse(item.path, by: program) }

                let (removed, partialError) = try remove(
                    item, target: target, keeping: busy, scope: scope, options: options)
                entries += removed
                // Some of the item is gone and some stayed: both get reported.
                if let partialError { skipped.append((item.path, Self.reason(partialError))) }
                // One line per item, also when it was taken apart around a running tool.
                try? deletionLog.append(DeletionEntry(
                    path: item.path,
                    bytes: partialError == nil ? item.estimatedBytes : removed.reduce(0) { $0 + $1.bytes },
                    movedToTrash: removed.first?.movedToTrash ?? false,
                    dryRun: options.dryRun,
                    trashedPath: removed.count == 1 ? removed[0].trashedPath : nil,
                    targetID: target.id
                ))
            } catch {
                if HoldingArea.isOutOfSpace(error) { withoutRoom.append(item.path) }
                skipped.append((item.path, Self.reason(error)))
            }
        }

        var result = DeletionResult(
            entries: entries,
            bytesFreed: entries.reduce(0) { $0 + $1.bytes },
            skippedPaths: skipped,
            freeSpaceBefore: freeBefore,
            freeSpaceAfter: diskMonitor.availableCapacityBytes()
        )
        result.pathsWithoutRoomForUndo = withoutRoom
        return result
    }

    private func remove(
        _ item: ResolvedPath, target: CleanupTarget, keeping busy: [String],
        scope: CleanupScope, options: CleanerOptions
    ) throws -> (entries: [DeletionEntry], partialError: Error?) {
        func entry(path: String, bytes: Int64, inTrash: Bool = false, waitingAt: String? = nil) -> DeletionEntry {
            DeletionEntry(path: path, bytes: bytes, movedToTrash: inTrash, dryRun: options.dryRun,
                          trashedPath: waitingAt, targetID: target.id)
        }
        // The scan measured this item and the screen showed that number. Reading a large
        // tree again would take longer than the clean itself.
        let bytes = item.estimatedBytes > 0 ? item.estimatedBytes : sizeCalculator.reclaimableSize(at: item.path)
        if options.dryRun { return ([entry(path: item.path, bytes: bytes)], nil) }

        if target.action == .simctlDeleteDevice {
            // `simctl` also unregisters the device, a plain delete would not.
            try runSimctl(["delete", (item.path as NSString).lastPathComponent], timeout: 120)
            return ([entry(path: item.path, bytes: bytes)], nil)
        }

        let paths = busy.isEmpty ? [item.path] : parts(of: item.path, without: busy)
        var entries: [DeletionEntry] = []
        var firstError: Error?
        for path in paths {
            do {
                if path != item.path { try validator.validate(path, in: scope).get() }
                let (inTrash, waitingAt) = try dispose(of: path, target: target, disposal: options.disposal)
                // The item was measured as one; its first part carries the figure.
                entries.append(entry(path: path, bytes: entries.isEmpty ? bytes : 0, inTrash: inTrash, waitingAt: waitingAt))
            } catch {
                firstError = firstError ?? error
                // A delete that stops halfway, at a locked file say, still deleted
                // something. That part belongs in the figures and in the log.
                if paths.count == 1, fileManager.isRealDirectory(path) {
                    let gone = bytes - sizeCalculator.reclaimableSize(at: path)
                    if gone > 0 { entries.append(entry(path: path, bytes: gone)) }
                }
            }
        }
        if entries.isEmpty, let firstError { throw firstError }
        return (entries, firstError)
    }

    /// Everything in `path` except the folders a running program uses.
    private func parts(of path: String, without busy: [String]) -> [String] {
        ((try? fileManager.contentsOfDirectory(atPath: path)) ?? []).sorted().flatMap { name -> [String] in
            let child = path + "/" + name
            if busy.contains(where: { CleanupScope.path(child, isInside: $0) }) { return [] }
            if busy.contains(where: { CleanupScope.path($0, isInside: child) }) { return parts(of: child, without: busy) }
            return [child]
        }
    }

    private func dispose(
        of path: String, target: CleanupTarget, disposal: Disposal
    ) throws -> (inTrash: Bool, waitingAt: String?) {
        if target.bypassesTrash {
            try HoldingArea.forceRemove(path)
            return (false, nil)
        }
        switch disposal {
        case .delete:
            try HoldingArea.forceRemove(path)
            return (false, nil)
        case .undoable(let trashIrreplaceable):
            if trashIrreplaceable && target.comeback == .never { return (true, try trash(path)) }
            return (false, try holdingArea.park(path))
        case .trash:
            return (true, try trash(path))
        }
    }

    private func trash(_ path: String) throws -> String? {
        var destination: NSURL?
        try fileManager.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: &destination)
        return destination?.path
    }

    private static func reason(_ error: Error) -> String {
        if case SafetyError.inUse(_, let program) = error {
            return L10n.f("skip.inUse", "in use by %@", program)
        }
        if case SafetyError.cannotTellWhatIsInUse = error {
            return L10n.t("skip.cannotTell", "macOS did not say which files are in use")
        }
        return (error as? SafetyError).map(String.init(describing:)) ?? error.localizedDescription
    }

    // MARK: - Undo

    /// Put cleaned items back where they were.
    ///
    /// Both sides of the move are validated: the item must be waiting in Dusty's holding
    /// folder or in the user's Trash, and its destination must pass `SafetyValidator` for
    /// the target that cleaned it. A crafted or stale entry can neither pull files from
    /// elsewhere nor plant them outside the allowlist (say, in LaunchAgents).
    ///
    /// An item whose place is taken again goes to the Trash under its own name, where
    /// somebody can still find it.
    @discardableResult
    public func restore(_ entries: [DeletionEntry]) -> RestoreResult {
        var restored = 0
        var failures: [(path: String, reason: String)] = []
        var scopes: [String: CleanupScope] = [:]
        for entry in entries {
            do {
                guard let source = entry.trashedPath, holdingArea.contains(source) || isInsideTrash(source) else {
                    throw SafetyError.invalidPath(entry.trashedPath ?? entry.path)
                }
                guard let id = entry.targetID, let target = CleanupTargetRegistry.target(id: id) else {
                    throw SafetyError.pathNotInAllowlist(entry.path)
                }
                let scope = scopes[id] ?? validator.restoreScope(for: target)
                scopes[id] = scope
                try validator.validate(entry.path, in: scope).get()

                let parent = (entry.path as NSString).deletingLastPathComponent
                try fileManager.createDirectory(atPath: parent, withIntermediateDirectories: true)
                if holdingArea.contains(source) {
                    try holdingArea.restore(source, to: entry.path)
                } else {
                    try fileManager.moveItem(atPath: source, toPath: entry.path)
                }
                restored += 1
            } catch {
                if let source = entry.trashedPath, holdingArea.contains(source), access(source, F_OK) == 0,
                   let named = try? holdingArea.rename(source, toNameOf: entry.path) {
                    _ = try? trash(named)
                    rmdir((named as NSString).deletingLastPathComponent)
                }
                failures.append((entry.path, Self.reason(error)))
            }
        }
        return RestoreResult(restoredCount: restored, failures: failures)
    }

    /// Delete the items waiting in the holding folder for good, which is when their space
    /// comes back. Items in the Trash are never touched: those are the user's to empty.
    @discardableResult
    public func purge(_ entries: [DeletionEntry]) -> Int {
        entries.reduce(0) { count, entry in
            guard let parked = entry.trashedPath, holdingArea.contains(parked),
                  (try? holdingArea.remove(parked)) != nil else { return count }
            return count + 1
        }
    }

    /// Finish the cleans of an earlier run that ended while they could still be undone,
    /// and get the holding folder ready.
    public func purgeLeftovers(olderThan age: TimeInterval = 120) {
        holdingArea.prepare()
        holdingArea.removeLeftovers(olderThan: age)
    }

    /// The same as `purge`, for the moment Dusty quits: a separate process does the work,
    /// so quitting does not have to wait for it.
    public func purgeAfterQuit(_ entries: [DeletionEntry]) {
        let parked = entries.compactMap(\.trashedPath).filter(holdingArea.contains)
        guard !parked.isEmpty else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/rm")
        process.arguments = ["-rf", "--"] + parked
        try? process.run()
    }

    private func isInsideTrash(_ path: String) -> Bool {
        // The Trash reports its items by their real location.
        let path = Paths.standardized(path)
        guard !path.split(separator: "/").contains("..") else { return false }
        let trash = homeDirectory.path + "/.Trash"
        return path.hasPrefix(trash + "/") || path.hasPrefix(Paths.resolved(trash) + "/")
    }

    // MARK: - External commands

    private struct CommandError: LocalizedError {
        let errorDescription: String?
    }

    private func runCommand(_ action: CleanupAction, item: ResolvedPath, dryRun: Bool) throws -> DeletionEntry {
        var bytes = item.estimatedBytes
        let command: String
        switch action {
        case .simctlDeleteUnavailable:
            command = "simctl delete unavailable"
            if !dryRun { try runSimctl(["delete", "unavailable"], timeout: 300) }
        case .tmutilDeleteSnapshot:
            command = "tmutil deletelocalsnapshots \(item.path)"
            if !dryRun, !TimeMachineSnapshotHelper.deleteSnapshot(dateToken: item.path) {
                throw CommandError(errorDescription: "Snapshot \(item.path) could not be removed")
            }
        case .dockerPrune:
            command = "docker system prune -af"
            if !dryRun { bytes = try runDockerPrune() }
        case .files, .simctlDeleteDevice:
            throw SafetyError.invalidPath(item.path)
        }
        return DeletionEntry(path: command, bytes: bytes, movedToTrash: false, dryRun: dryRun)
    }

    private func runSimctl(_ arguments: [String], timeout: TimeInterval) throws {
        guard let result = ProcessRunner.run("/usr/bin/xcrun", arguments: ["simctl"] + arguments, timeout: timeout) else {
            throw CommandError(errorDescription: "simctl timed out or could not launch")
        }
        guard result.status == 0 else { throw failure(of: "simctl", result) }
    }

    /// Prune unused images, build cache, stopped containers and networks. `--volumes` is
    /// left out on purpose: anonymous volumes routinely hold real data (databases,
    /// uploads) that cannot be downloaded again.
    private func runDockerPrune() throws -> Int64 {
        guard let docker = DockerCLI.path(fileManager: fileManager) else {
            throw CommandError(errorDescription: "Docker not installed")
        }
        // A big prune can legitimately run for minutes; a wedged daemon must not hold the
        // clean forever.
        guard let result = ProcessRunner.run(docker, arguments: ["system", "prune", "-af"], timeout: 600) else {
            throw CommandError(errorDescription: "docker prune timed out or could not launch")
        }
        guard result.status == 0 else { throw failure(of: "docker prune", result) }
        return DockerCLI.parseReclaimed(result.stdout)
    }

    private func failure(of command: String, _ result: ProcessRunner.Output) -> CommandError {
        let message = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return CommandError(errorDescription: message.isEmpty ? "\(command) failed" : message)
    }
}

// MARK: - Helpers

/// Carries a task's cancellation to threads that are not part of the task.
/// `@unchecked Sendable`: the flag is guarded by `lock`.
private final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock(); defer { lock.unlock() }
        cancelled = true
    }
}

/// `@unchecked Sendable`: the figures are guarded by `lock`.
private final class ProgressCounter: @unchecked Sendable {
    let total: Int
    private let lock = NSLock()
    private var completed = 0
    private var bytes: Int64 = 0

    init(total: Int) { self.total = total }

    func add(_ found: Int64) -> (completed: Int, bytes: Int64) {
        lock.lock(); defer { lock.unlock() }
        completed += 1
        bytes += found
        return (completed, bytes)
    }
}

extension CleanerEngine {
    public func validatePath(_ path: String, for target: CleanupTarget) -> Result<Void, SafetyError> {
        validator.validateDeletionPath(path, for: target)
    }

    public func expandPath(_ template: String) -> String {
        validator.expandPath(template)
    }
}

extension SafetyError: CustomStringConvertible {
    public var description: String {
        switch self {
        case .pathNotInAllowlist(let p): return "Not in allowlist: \(p)"
        case .prohibitedPath(let p): return "Prohibited path: \(p)"
        case .symlinkRefusal(let p): return "Symlink refused: \(p)"
        case .outsideBootVolume(let p): return "Outside boot volume: \(p)"
        case .pathTraversal(let p): return "Path traversal: \(p)"
        case .invalidPath(let p): return "Invalid path: \(p)"
        case .inUse(let p, let program): return "In use by \(program): \(p)"
        case .cannotTellWhatIsInUse: return "Could not read which files are in use"
        }
    }
}
