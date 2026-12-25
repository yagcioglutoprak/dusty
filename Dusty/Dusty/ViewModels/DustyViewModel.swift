import Foundation
import AppKit
import UserNotifications
import CleanerEngine

/// The screens of the panel. Home is the root; the others push over it.
enum PanelRoute: Hashable {
    case home
    case level(CleanupLevel)
    case makeRoom
    case memory
    case settings
}

/// Something the user asked to clean, waiting for the last confirmation: a whole level
/// or a plan that makes room.
struct CleanRequest: Identifiable, Equatable {
    enum Source: Equatable {
        case level(CleanupLevel)
        case plan
    }

    let source: Source
    let items: [ResolvedPath]
    /// The disk is too full to set the items aside first.
    var withoutUndo = false
    var id: String { items.map(\.id).joined() }

    var bytes: Int64 { items.reduce(0) { $0 + $1.estimatedBytes } }
}

@MainActor
final class DustyViewModel: ObservableObject {
    @Published var freeSpaceBytes: Int64 = 0
    @Published var totalSpaceBytes: Int64 = 0
    @Published var scanResult: FullScanResult?
    @Published var isScanning = false
    @Published var isCleaning = false
    @Published var cleaningSource: CleanRequest.Source?
    @Published var lastDeletionResult: DeletionResult?
    @Published var errorMessage: String?
    @Published var pendingClean: CleanRequest?
    /// When the last clean finished, so the dust can blow off the disk once.
    @Published var dustClearedAt: Date?

    /// How much space the user asked for on the "make room" screen.
    @Published var roomGoal: Int64 = 20_000_000_000 {
        didSet { if roomGoal != oldValue { replan() } }
    }
    @Published private(set) var roomPlan: RoomPlanner.Plan?
    /// Items the user took out of the plan or added to it by hand.
    @Published var planRemoved: Set<String> = []
    @Published var planAdded: Set<String> = []
    @Published var scanProgress: ScanProgress?
    @Published var hasScannedOnce = false
    @Published var canUndo = false
    @Published var bannerStyle: ResultBannerStyle = .reclaimed
    /// When the current undo window closes, for the countdown ring on the receipt.
    @Published var undoDeadline: Date?

    /// Which screen the panel shows. Navigation lives here, not in the views, so a
    /// notification action or an insight can move the panel to the right place.
    @Published var route: PanelRoute = .home
    /// A target to scroll to and highlight on the level screen (set by an insight).
    @Published var focusedTargetID: String?

    /// Reclaimable Safe-level space found by the silent background scan. Drives the
    /// menu bar "to clean" suffix. Separate from `scanResult` so a background scan never
    /// clobbers the selections in an open panel.
    @Published var backgroundReclaimableBytes: Int64 = 0
    @Published var lastBackgroundScanAt: Date?

    /// Scan-derived observations (orphaned tool data, untouched caches) and the
    /// disk's direction of travel. Read-only pointers; nothing here selects or
    /// deletes anything.
    @Published var advisories: [Advisory] = []
    @Published var diskForecast: DiskForecast?

    private let engine = CleanerEngine()
    private let diskMonitor = DiskSpaceMonitor()
    private let diskHistory = DiskHistoryStore.shared
    private var refreshTask: Task<Void, Never>?
    private var scanTask: Task<Void, Never>?
    private var undoEntries: [DeletionEntry] = []
    private var undoTask: Task<Void, Never>?
    /// Levels the current undo window touches, so undo can rescan them.
    private var undoLevels: Set<CleanupLevel> = []
    /// What the last clean added to the lifetime stats, so an undo takes back exactly that.
    private var lastCreditedBytes: Int64 = 0
    private var appObservers: [NSObjectProtocol] = []
    private var wasDiskLow = false

    private var autoScan: AutoScanController?
    private var isBackgroundScanning = false
    /// Free space at the last background scan, for the "free space dropped sharply" trigger.
    private var freeSpaceAtLastBackgroundScan: Int64?
    /// A background scan fires when free space falls by more than this since the last one.
    private let freeSpaceDropTriggerBytes: Int64 = 2 * 1_073_741_824

    /// After a clean, macOS's "available" figure lags the real deletion by
    /// seconds (and items wait in the holding folder until the undo time is over).
    /// We project the reclaimed space immediately and hold this floor so the
    /// laggy OS value can't snap the number back down before it catches up.
    private var freeSpaceFloor: Int64?
    private var freeSpaceFloorExpiry: Date?

    /// How long a clean stays undoable before its items are deleted for good.
    static let undoWindow: TimeInterval = 30

    /// False for an inert model (rendered snapshots): no timers, no background
    /// scans, no notification hooks, and nothing measures the real disk.
    private let startsServices: Bool

    init(startsServices: Bool = true) {
        self.startsServices = startsServices
        guard startsServices else { return }
        refreshFreeSpace()
        startAutoRefresh(interval: AppSettings.shared.refreshIntervalSeconds)
        LowDiskNotifier.configure(delegate: NotificationCoordinator.shared)
        NotificationCoordinator.shared.onCleanSafe = { [weak self] in self?.handleCleanSafeFromNotification() }
        NotificationCoordinator.shared.onShowMemory = { [weak self] in
            self?.open(.memory)
            MenuBarPanel.open()
        }
        autoScan = AutoScanController(viewModel: self, settings: AppSettings.shared)
        // A clean that could still be undone when Dusty quit was confirmed all the same.
        let engine = self.engine
        Task.detached(priority: .utility) { engine.purgeLeftovers() }
        observeApps()
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.finishCleanBeforeQuitting() }
        }
    }

    /// "In use by Spotify" has to go away when Spotify quits, and appear when it opens.
    private func observeApps() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didTerminateApplicationNotification, NSWorkspace.didLaunchApplicationNotification] {
            appObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    // Helpers take a moment longer to exit than the app itself.
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    await self?.refreshUsage()
                }
            })
        }
    }

    /// Ask again which items are in use, without measuring anything.
    func refreshUsage() async {
        guard startsServices, !isScanning, !isCleaning, let scan = scanResult, MenuBarPanel.isOpen else { return }
        let fresh = await engine.refreshingUsage(of: scan)
        // The user may have ticked something in the meantime: take over the usage only.
        guard var current = scanResult, current.scannedAt == fresh.scannedAt else { return }
        let usedBy = Dictionary(
            fresh.targetResults.flatMap(\.resolvedPaths).map { ($0.id, $0.inUseBy) }, uniquingKeysWith: { first, _ in first })
        for (level, result) in current.levelResults {
            var targets = result.targetResults
            for t in targets.indices {
                for p in targets[t].resolvedPaths.indices {
                    if let program = usedBy[targets[t].resolvedPaths[p].id] { targets[t].resolvedPaths[p].inUseBy = program }
                }
            }
            current.levelResults[level] = LevelScanResult(level: level, targetResults: targets)
        }
        scanResult = current
        replan()
    }

    func startAutoRefresh(interval: TimeInterval) {
        guard startsServices else { return }
        refreshTask?.cancel()
        refreshFreeSpace()
        refreshTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                guard !Task.isCancelled else { break }
                refreshFreeSpace()
            }
        }
    }

    func refreshFreeSpace() {
        guard startsServices else { return }
        let real = diskMonitor.freeSpaceBytes()
        if let floor = freeSpaceFloor, let expiry = freeSpaceFloorExpiry, real < floor, Date() < expiry {
            // OS hasn't caught up to the reclaim yet: hold the projected value.
            freeSpaceBytes = floor
        } else {
            freeSpaceFloor = nil
            freeSpaceFloorExpiry = nil
            freeSpaceBytes = real
        }
        totalSpaceBytes = diskMonitor.totalSpaceBytes()
        // Low-disk detection keys off the REAL free space, not the post-clean projected
        // floor: during the floor window `freeSpaceBytes` is optimistic and could mask a
        // genuine low-disk state (or vice versa). The displayed value can stay projected;
        // the crossing and its notification must reflect ground truth.
        let realLow = totalSpaceBytes > 0 && Double(real) / Double(totalSpaceBytes) < Self.lowDiskRatio
        if realLow && !wasDiskLow {
            LowDiskNotifier.notifyLowDisk(freeBytes: real)
            // A fresh scan at the low-disk line keeps the menu bar figure honest.
            requestBackgroundScan(trigger: .lowDisk)
        }
        wasDiskLow = realLow

        // The reactive auto-clean keys off the same ground-truth figure, every tick,
        // not just the crossing: the policy's threshold and cooldown do the gating.
        reactiveAutoCleanIfNeeded(freeBytes: real)

        // Caches grew enough to be worth re-checking: rescan off the existing sampler.
        if let baseline = freeSpaceAtLastBackgroundScan,
           baseline - freeSpaceBytes > freeSpaceDropTriggerBytes {
            requestBackgroundScan(trigger: .freeSpaceDrop)
        }

        // Feed the trend with the REAL figure, never the post-clean projected floor:
        // an optimistic sample would flatten the very slope a clean should improve.
        if diskHistory.record(freeBytes: real) {
            diskForecast = diskHistory.forecast()
        }
    }

    private func clearFreeSpaceFloor() {
        freeSpaceFloor = nil
        freeSpaceFloorExpiry = nil
    }

    // MARK: - Background scanner (silent, scan-only)

    /// Entry point for every background-scan trigger. Consults the pure policy, then runs a
    /// silent Safe-level scan that updates only the menu bar figure, never the panel selections.
    func requestBackgroundScan(trigger: AutoScanTrigger) {
        guard startsServices, AppSettings.shared.autoScanEnabled, !isBackgroundScanning else { return }
        let allowed = AutoScanPolicy.shouldScan(
            trigger: trigger,
            now: Date(),
            lastScanAt: lastBackgroundScanAt,
            isUserScanning: isScanning,
            isCleaning: isCleaning,
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled
        )
        guard allowed else { return }
        isBackgroundScanning = true
        Task { await performBackgroundScan() }
    }

    private func performBackgroundScan() async {
        let result = await engine.scan(levels: [.safe], sizingPolicy: .cached)
        backgroundReclaimableBytes = result.levelResults[.safe]?.selectedBytes ?? 0
        lastBackgroundScanAt = Date()
        freeSpaceAtLastBackgroundScan = freeSpaceBytes
        isBackgroundScanning = false
    }

    // MARK: - Scheduled auto-clean (opt-in)

    private var isAutoCleaning = false

    /// Runs the opt-in scheduled clean when its period has elapsed. Called from the
    /// same triggers as the background scanner. The pure `AutoCleanPolicy` holds the
    /// gates (busy, Low Power Mode, dry-run-by-default, period math).
    func autoCleanIfDue() {
        let settings = AppSettings.shared
        if settings.autoCleanEnabled, settings.lastAutoCleanAt == nil {
            // Enabled before this baseline existed: start the period now.
            settings.lastAutoCleanAt = Date()
            return
        }
        guard autoCleanAllowed(trigger: .scheduled, freeBytes: freeSpaceBytes) else { return }
        isAutoCleaning = true
        Task { await performAutoClean(trigger: .scheduled) }
    }

    /// The reactive path: free space dropped below the user's threshold, clean now
    /// instead of waiting for the calendar. Fed by the free-space sampler with the
    /// REAL figure (never the post-clean projected floor); the policy's cooldown
    /// keeps a disk that stays low from turning into a delete attempt per tick.
    private func reactiveAutoCleanIfNeeded(freeBytes: Int64) {
        guard autoCleanAllowed(trigger: .lowDisk, freeBytes: freeBytes) else { return }
        isAutoCleaning = true
        Task { await performAutoClean(trigger: .lowDisk) }
    }

    private func autoCleanAllowed(trigger: AutoCleanTrigger, freeBytes: Int64) -> Bool {
        let settings = AppSettings.shared
        guard settings.hasSeenWelcome else { return false }
        return AutoCleanPolicy.shouldClean(
            trigger: trigger,
            now: Date(),
            scheduleEnabled: settings.autoCleanEnabled,
            scheduleIntervalDays: settings.autoCleanFrequencyDays,
            lastScheduledCleanAt: settings.lastAutoCleanAt,
            reactiveEnabled: settings.autoCleanWhenLowDisk,
            freeBytes: freeBytes,
            reactiveThresholdBytes: Int64(settings.autoCleanLowDiskThresholdGB) * 1_073_741_824,
            lastReactiveCleanAt: settings.lastReactiveAutoCleanAt,
            isBusy: isScanning || isCleaning || isAutoCleaning,
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            dryRunDefault: settings.dryRunDefault
        )
    }

    private func performAutoClean(trigger: AutoCleanTrigger) async {
        defer { isAutoCleaning = false }
        let settings = AppSettings.shared
        guard let outcome = await SafeCleanRunner.run(engine: engine, levels: settings.autoCleanLevels) else {
            // nil means a clean is already in flight (gate held): leave the clocks
            // untouched so the next trigger retries instead of losing the period.
            return
        }
        // The clean ran (whether or not it found anything), so its clock is satisfied:
        // stamp now. Each trigger stamps only its own clock; a reactive clean must not
        // silently push the scheduled one out by a full period, or vice versa.
        switch trigger {
        case .scheduled: settings.lastAutoCleanAt = Date()
        case .lowDisk: settings.lastReactiveAutoCleanAt = Date()
        }
        refreshFreeSpace()
        if outcome.bytesFreed > 0 {
            AutoCleanNotifier.notify(bytesFreed: outcome.bytesFreed, trigger: trigger)
        }
        // Keep the menu bar figure and an open panel honest after the clean.
        backgroundReclaimableBytes = 0
        lastBackgroundScanAt = Date()
        freeSpaceAtLastBackgroundScan = freeSpaceBytes
        if scanResult != nil {
            await rescan(levels: Set(settings.autoCleanLevels), settings: settings)
        }
    }

    /// Formatted reclaimable space for the menu bar, or nil when there is nothing worth
    /// showing yet (no scan completed, or under 1 GB) so the label never reads "0 GB to clean".
    var menuBarReclaimableSuffix: String? {
        guard lastBackgroundScanAt != nil, backgroundReclaimableBytes >= 1_073_741_824 else { return nil }
        return DiskSpaceMonitor.formatBytes(backgroundReclaimableBytes)
    }

    /// A scan result older than this is refreshed automatically when the panel opens.
    private static let scanStaleAfter: TimeInterval = 3600

    func scanIfNeeded(settings: AppSettings) {
        guard startsServices, !isScanning, !isCleaning else { return }
        guard let scannedAt = scanResult?.scannedAt else {
            startScan(settings: settings)
            return
        }
        // The app runs for weeks; without this, the panel keeps showing whatever the
        // first open found. Cached sizing makes the refresh near-instant when the
        // cache directories haven't changed.
        if Date().timeIntervalSince(scannedAt) > Self.scanStaleAfter {
            startScan(settings: settings, sizingPolicy: .cached)
        }
    }

    func startScan(settings: AppSettings, sizingPolicy: SizeCachePolicy = .fresh) {
        guard startsServices else { return }
        scanTask?.cancel()
        scanTask = Task { await scan(settings: settings, sizingPolicy: sizingPolicy) }
    }

    func cancelScan() {
        scanTask?.cancel()
        isScanning = false
        scanProgress = nil
    }

    func scan(settings: AppSettings, clearResult: Bool = true, sizingPolicy: SizeCachePolicy = .fresh) async {
        guard !isScanning else { return }
        isScanning = true
        errorMessage = nil
        if clearResult { lastDeletionResult = nil }
        scanProgress = ScanProgress(
            completed: 0,
            total: 0,
            currentTargetName: L10n.t("panel.scan.starting", "Starting…")
        )

        let result = await engine.scan(options: settings.cleanerOptions, sizingPolicy: sizingPolicy) { [weak self] progress in
            Task { @MainActor in
                guard let self, self.isScanning else { return }
                // Reports arrive from several threads; never let the bar run backwards.
                if let shown = self.scanProgress, progress.total > 0, shown.total == progress.total,
                   shown.completed > progress.completed { return }
                self.scanProgress = progress
            }
        }

        guard !Task.isCancelled else {
            isScanning = false
            scanProgress = nil
            return
        }
        scanResult = result
        hasScannedOnce = true
        isScanning = false
        scanProgress = nil
        replan()
        refreshAdvisories(for: result)
    }

    /// Advisories walk parts of the scanned trees to double-check staleness, so
    /// they run off the main actor and land whenever they land.
    private func refreshAdvisories(for result: FullScanResult) {
        diskForecast = diskHistory.forecast()
        Task { [weak self] in
            let found = await Task.detached(priority: .utility) {
                SmartAdvisor().advisories(for: result)
            }.value
            // A newer scan may have finished meanwhile; only publish for the current one.
            guard let self, self.scanResult?.scannedAt == result.scannedAt else { return }
            self.advisories = found
        }
    }

    // MARK: - Clean

    func requestClean(level: CleanupLevel) {
        request(CleanRequest(source: .level(level), items: cleanablePaths(for: level)), blockedBy: blockingApps(for: level))
    }

    func requestPlanClean() {
        request(CleanRequest(source: .plan, items: plannedItems), blockedBy: [])
    }

    private func request(_ request: CleanRequest, blockedBy apps: [String]) {
        guard !request.items.isEmpty else {
            errorMessage = apps.isEmpty
                ? L10n.t("error.noSelection", "Select at least one item to clean.")
                : L10n.f("error.quitApps", "Quit %@ to clean their caches.", apps.formatted(.list(type: .and)))
            return
        }
        pendingClean = request
    }

    func confirmClean(settings: AppSettings) async {
        guard let request = pendingClean else { return }
        pendingClean = nil
        guard let scan = scanResult else { return }
        // Hold the process-wide gate so a Shortcuts action or scheduled auto-clean
        // cannot delete the same targets underneath this clean.
        guard CleanCoordinator.shared.beginClean() else {
            errorMessage = L10n.t("error.cleanInProgress", "A clean is already in progress. Try again in a moment.")
            return
        }
        defer { CleanCoordinator.shared.endClean() }
        finalizeUndo()
        isCleaning = true
        cleaningSource = request.source
        errorMessage = nil

        var options = settings.cleanerOptions
        if request.withoutUndo { options.disposal = .delete }
        let targets = scan.targetResults.map(\.target)
        let result = await engine.delete(paths: request.items, targets: targets, options: options)
        lastDeletionResult = result
        isCleaning = false
        cleaningSource = nil

        let withoutRoom = Set(result.pathsWithoutRoomForUndo)
        if !withoutRoom.isEmpty {
            // Irreplaceable items stay: they only ever leave through the Trash.
            let items = request.items.filter {
                withoutRoom.contains($0.path) && CleanupTargetRegistry.target(id: $0.targetID)?.comeback != .never
            }
            if !items.isEmpty { pendingClean = CleanRequest(source: request.source, items: items, withoutUndo: true) }
        }
        if !result.skippedPaths.isEmpty && result.entries.isEmpty && pendingClean == nil {
            errorMessage = L10n.t("error.cleanupFailed", "Cleanup failed: check permissions or try again.")
        }

        // Items in the Trash free nothing until the user empties it, so they count
        // neither for the free space shown now nor for the lifetime total.
        let freed = options.dryRun ? 0 : result.bytesFreed - result.bytesInTrash
        lastCreditedBytes = max(0, freed)
        if freed > 0 {
            let projected = freeSpaceBytes + freed
            freeSpaceFloor = projected
            freeSpaceFloorExpiry = Date().addingTimeInterval(Self.undoWindow + 20)
            freeSpaceBytes = projected
            dustClearedAt = Date()
            CleanStatsStore.shared.record(source: request.source, bytes: freed, items: result.entries.count)
            RefillStore.shared.record(result)
        } else {
            refreshFreeSpace()
        }

        let levels = Set(request.items.compactMap { CleanupTargetRegistry.target(id: $0.targetID)?.level })
        let waiting = result.entries.filter { $0.trashedPath != nil }
        if waiting.isEmpty {
            canUndo = false
            bannerStyle = .reclaimed
        } else {
            undoEntries = waiting
            undoLevels = levels
            canUndo = true
            bannerStyle = .undoable
            undoDeadline = Date().addingTimeInterval(Self.undoWindow)
            scheduleUndoPurge()
        }
        if request.source == .plan, route == .makeRoom { route = .home }
        await rescan(levels: levels, settings: settings)
    }

    /// Put the items of the last clean back where they were.
    func undoLastDeletion() {
        undoTask?.cancel()
        guard !undoEntries.isEmpty else { canUndo = false; return }
        let entries = undoEntries
        let levels = undoLevels
        undoEntries = []
        canUndo = false
        undoDeadline = nil
        dustClearedAt = nil
        // The space is taken again, so the lifetime total gives it back too.
        if lastCreditedBytes > 0 { CleanStatsStore.shared.unrecordLast(bytes: lastCreditedBytes) }
        lastCreditedBytes = 0
        lastDeletionResult = nil
        clearFreeSpaceFloor()
        let engine = self.engine
        Task {
            let result = await Task.detached { engine.restore(entries) }.value
            if !result.failures.isEmpty {
                self.errorMessage = L10n.f(
                    "error.restorePartial",
                    "Restored %1$d of %2$d items. Some could not be moved back (the original location may be occupied).",
                    result.restoredCount,
                    entries.count
                )
            }
            self.refreshFreeSpace()
            await self.rescan(levels: levels, settings: AppSettings.shared)
        }
    }

    private func scheduleUndoPurge() {
        undoTask?.cancel()
        undoTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.undoWindow * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.finalizeUndo()
        }
    }

    /// The undo time is over: delete what waits in the holding folder. Items in the Trash
    /// stay there for the user to empty.
    private func finalizeUndo() {
        undoTask?.cancel()
        undoDeadline = nil
        guard canUndo, !undoEntries.isEmpty else { canUndo = false; return }
        let entries = undoEntries
        undoEntries = []
        canUndo = false
        bannerStyle = lastCreditedBytes > 0 ? .reclaimed : .trashed
        let engine = self.engine
        Task {
            _ = await Task.detached(priority: .utility) { engine.purge(entries) }.value
            // The space only comes back now. Measure again, so the receipt shows the real
            // figure and not the one from while the items were still waiting.
            if let last = self.lastDeletionResult {
                self.lastDeletionResult = DeletionResult(
                    entries: last.entries,
                    bytesFreed: last.bytesFreed,
                    skippedPaths: last.skippedPaths,
                    freeSpaceBefore: last.freeSpaceBefore,
                    freeSpaceAfter: self.diskMonitor.availableCapacityBytes()
                )
            }
            self.refreshFreeSpace()
        }
    }

    private func finishCleanBeforeQuitting() {
        guard canUndo else { return }
        engine.purgeAfterQuit(undoEntries)
    }

    // MARK: - Making room

    /// Work out a new plan. Items somebody removed or added by hand stay that way.
    func replan() {
        guard let scan = scanResult else { roomPlan = nil; return }
        roomPlan = RoomPlanner.plan(goal: roomGoal, in: scan)
    }

    func openMakeRoom(goal: Int64) {
        planRemoved = []
        planAdded = []
        roomGoal = goal
        replan()
        open(.makeRoom)
    }

    var plannedItems: [ResolvedPath] {
        guard let scan = scanResult, let plan = roomPlan else { return [] }
        let picked = plan.picked.subtracting(planRemoved).union(planAdded)
        return scan.targetResults.flatMap(\.resolvedPaths).filter { picked.contains($0.id) && $0.inUseBy == nil }
    }

    func togglePlanned(_ item: ResolvedPath) {
        if roomPlan?.picked.contains(item.id) == true {
            planRemoved.formSymmetricDifference([item.id])
        } else {
            planAdded.formSymmetricDifference([item.id])
        }
    }

    /// The most a plan can reach without asking for anything irreplaceable.
    var reachableBytes: Int64 { scanResult.map { RoomPlanner.reachableBytes(in: $0) } ?? 0 }

    /// Three round amounts that make sense for what this Mac has to give.
    var suggestedGoals: [Int64] {
        let gigabyte: Int64 = 1_000_000_000
        let steps: [Int64] = [5, 10, 20, 30, 50, 75, 100, 150, 200, 300].map { $0 * gigabyte }
        let safe = cleanableBytes(for: .safe)
        let fitting = steps.filter { $0 > safe && $0 <= reachableBytes }
        guard fitting.count > 3 else { return fitting }
        return [fitting[0], fitting[fitting.count / 2], fitting[fitting.count - 1]]
    }

    // MARK: - Apps in the way

    /// The running app behind an "in use by" name, when it is one a person can quit.
    func quittableApp(named name: String) -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { app in
            app.activationPolicy == .regular && app.processIdentifier != getpid()
                && app.bundleURL?.deletingPathExtension().lastPathComponent == name
        }
    }

    /// Quit it the way ⌘Q does. The list updates once it is gone.
    func quit(_ app: NSRunningApplication) { app.terminate() }

    func handleCleanSafeFromNotification() {
        route = .home
        MenuBarPanel.open()
        Task {
            if scanResult == nil { await scan(settings: AppSettings.shared) }
            requestClean(level: .safe)
        }
    }

    /// Refresh some levels in place (cheaper than a full scan).
    private func rescan(levels: Set<CleanupLevel>, settings: AppSettings) async {
        guard !levels.isEmpty else { return }
        let result = await engine.scan(levels: levels, options: settings.cleanerOptions)
        guard let scan = scanResult else { return }
        scanResult = FullScanResult(levelResults: scan.levelResults.merging(result.levelResults) { _, new in new })
        replan()
    }

    func cancelConfirmation() {
        pendingClean = nil
    }

    func togglePathSelection(level: CleanupLevel, targetID: String, pathID: String) {
        mutateScanResult(level: level) { levelResult in
            guard let ti = levelResult.targetResults.firstIndex(where: { $0.id == targetID }),
                  let pi = levelResult.targetResults[ti].resolvedPaths.firstIndex(where: { $0.id == pathID })
            else { return }
            levelResult.targetResults[ti].resolvedPaths[pi].isSelected.toggle()
        }
    }

    func setAllSelected(level: CleanupLevel, targetID: String, selected: Bool) {
        mutateScanResult(level: level) { levelResult in
            guard let ti = levelResult.targetResults.firstIndex(where: { $0.id == targetID }) else { return }
            for i in levelResult.targetResults[ti].resolvedPaths.indices {
                let isUnknown = levelResult.targetResults[ti].resolvedPaths[i].isUnknown
                levelResult.targetResults[ti].resolvedPaths[i].isSelected = selected && !isUnknown
            }
        }
    }

    func selectedLevelBytes(_ level: CleanupLevel) -> Int64 {
        scanResult?.levelResults[level]?.selectedBytes ?? 0
    }

    // MARK: - Reclaimable summary

    /// What could go right now across every level: everything no program is using.
    var totalReclaimableBytes: Int64 { scanResult?.availableBytes ?? 0 }

    func reclaimableBytes(for level: CleanupLevel) -> Int64 {
        scanResult?.levelResults[level]?.availableBytes ?? 0
    }

    /// The apps worth quitting for a larger clean at the safe level, and what that adds.
    /// Only apps a person can quit, only when it is worth the trouble.
    var worthQuitting: (apps: [String], bytes: Int64)? {
        guard let safe = scanResult?.levelResults[.safe] else { return nil }
        var held: [String: Int64] = [:]
        for target in safe.targetResults { held.merge(target.busyBytes, uniquingKeysWith: +) }
        let apps = held.filter { $0.value >= 1_000_000_000 && quittableApp(named: $0.key) != nil }
            .sorted { $0.value > $1.value }
            .prefix(2)
        return apps.isEmpty ? nil : (apps.map(\.key), apps.reduce(0) { $0 + $1.value })
    }

    var hasReclaimableSpace: Bool { totalReclaimableBytes > 0 }

    /// Space the scan has found so far, while it runs.
    var bytesFoundSoFar: Int64 { scanProgress?.bytesFound ?? 0 }

    /// One-tap: clean every safe item (all auto-selected) after confirmation.
    func cleanSafe() { requestClean(level: .safe) }

    func levelResult(for level: CleanupLevel) -> LevelScanResult? {
        scanResult?.levelResults[level]
    }

    /// Programs that keep something ticked at this level busy.
    func blockingApps(for level: CleanupLevel) -> [String] {
        scanResult?.levelResults[level]?.runningAppsToQuit ?? []
    }

    func canClean(level: CleanupLevel) -> Bool {
        !cleanablePaths(for: level).isEmpty
    }

    /// What is ticked and not in use.
    func cleanablePaths(for level: CleanupLevel) -> [ResolvedPath] {
        scanResult?.levelResults[level]?.selectedPaths ?? []
    }

    func cleanableBytes(for level: CleanupLevel) -> Int64 {
        cleanablePaths(for: level).reduce(0) { $0 + $1.estimatedBytes }
    }

    var needsFullDiskAccess: Bool {
        scanResult?.levelResults.values.contains(where: \.needsFullDiskAccess) ?? false
    }

    func openDeletionLog() {
        NSWorkspace.shared.open(engine.logFileURL.deletingLastPathComponent())
        if FileManager.default.fileExists(atPath: engine.logFileURL.path) {
            NSWorkspace.shared.open(engine.logFileURL)
        }
    }

    func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    var menuBarLabel: String {
        DiskSpaceMonitor.formatFreeSpaceCompact(freeSpaceBytes)
    }

    /// "37% free" variant of the menu bar label. Falls back to the byte form until
    /// the total volume size is known (first refresh hasn't completed yet).
    var menuBarPercentLabel: String {
        guard totalSpaceBytes > 0 else { return menuBarLabel }
        return L10n.f("menubar.percentFree", "%d%% free", Int((freeSpaceRatio * 100).rounded()))
    }

    var freeSpaceRatio: Double {
        guard totalSpaceBytes > 0 else { return 0 }
        return Double(freeSpaceBytes) / Double(totalSpaceBytes)
    }

    /// Fraction of the volume below which the disk is treated as low.
    private static let lowDiskRatio = 0.15
    var isDiskLow: Bool { freeSpaceRatio < Self.lowDiskRatio }

    // MARK: - Navigation

    func open(_ destination: PanelRoute) {
        if case .level = destination {} else { focusedTargetID = nil }
        route = destination
    }

    func goHome() {
        focusedTargetID = nil
        route = .home
    }

    /// Follow an insight to the target it is about: open its level and highlight it.
    func focus(on advisory: Advisory) {
        guard let level = scanResult?.levelResults.first(where: { _, result in
            result.targetResults.contains { $0.id == advisory.targetID }
        })?.key else { return }
        focusedTargetID = advisory.targetID
        route = .level(level)
    }

    /// Where the home screen's secondary action should lead when there is nothing
    /// Safe to clean: the level holding the most space.
    var largestLevelWithItems: CleanupLevel? {
        CleanupLevel.allCases
            .filter { reclaimableBytes(for: $0) > 0 }
            .max { reclaimableBytes(for: $0) < reclaimableBytes(for: $1) }
    }

    // MARK: - Level-wide selection

    func setAllSelected(level: CleanupLevel, selected: Bool) {
        mutateScanResult(level: level) { levelResult in
            for ti in levelResult.targetResults.indices {
                for pi in levelResult.targetResults[ti].resolvedPaths.indices {
                    let isUnknown = levelResult.targetResults[ti].resolvedPaths[pi].isUnknown
                    levelResult.targetResults[ti].resolvedPaths[pi].isSelected = selected && !isUnknown
                }
            }
        }
    }

    func itemCount(for level: CleanupLevel) -> Int {
        scanResult?.levelResults[level]?.targetResults.reduce(0) { $0 + $1.resolvedPaths.count } ?? 0
    }

    func selectedCount(for level: CleanupLevel) -> Int {
        scanResult?.levelResults[level]?.selectedCount ?? 0
    }

    // MARK: - Receipt

    /// Close the result receipt. An undoable receipt stays until its window closes,
    /// so the Undo button cannot vanish out from under the pointer.
    func dismissResult() {
        guard !canUndo else { return }
        lastDeletionResult = nil
    }

    // MARK: - Disk

    /// Free space once `bytes` more is reclaimed, capped at the volume size.
    func projectedFreeBytes(afterReclaiming bytes: Int64) -> Int64 {
        let projected = freeSpaceBytes + max(0, bytes)
        return totalSpaceBytes > 0 ? min(projected, totalSpaceBytes) : projected
    }

    /// The boot volume's name as Finder shows it ("Macintosh HD").
    lazy var volumeName: String = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let name = try? home.resourceValues(forKeys: [.volumeLocalizedNameKey]).volumeLocalizedName
        return name ?? "Macintosh HD"
    }()

    private func mutateScanResult(level: CleanupLevel, _ mutate: (inout LevelScanResult) -> Void) {
        guard var scan = scanResult, var levelResult = scan.levelResults[level] else { return }
        mutate(&levelResult)
        scan.levelResults[level] = LevelScanResult(level: level, targetResults: levelResult.targetResults)
        scanResult = scan
    }
}
