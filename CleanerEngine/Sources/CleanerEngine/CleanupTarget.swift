import Foundation

/// How a target's selected items are removed. Modeled as a closed set rather than
/// magic strings so the scan and delete phases can never drift out of sync: a target
/// declares its action once, and the engine dispatches on the enum.
public enum CleanupAction: String, Codable, Sendable, Hashable {
    /// Ordinary filesystem deletion of validated paths (trash or permanent).
    case files
    /// `xcrun simctl delete unavailable` (no filesystem path).
    case simctlDeleteUnavailable
    /// `xcrun simctl delete <udid>`, where the UDID is the path's last component.
    case simctlDeleteDevice
    /// `docker system prune -af` (no filesystem path, no `--volumes`).
    case dockerPrune
    /// `tmutil deletelocalsnapshots <date>` for one Time Machine local snapshot
    /// (no filesystem path; the date token is the resolved path).
    case tmutilDeleteSnapshot

    /// True when the action is an external command with no real filesystem path,
    /// so path validation does not apply and must be skipped.
    public var isExternalCommand: Bool {
        switch self {
        case .files, .simctlDeleteDevice: return false
        case .simctlDeleteUnavailable, .dockerPrune, .tmutilDeleteSnapshot: return true
        }
    }
}

/// What happens after an item is gone. This, not where the item lives, decides how
/// carefully Dusty treats it: what is ticked by default, which items the planner takes
/// first, and what goes to the Trash instead of being deleted.
public enum Comeback: String, Codable, Sendable, Hashable, CaseIterable {
    /// The app fills it again on its own and nobody notices.
    case byItself
    /// Downloaded again the next time something needs it.
    case download
    /// Built again the next time, so one build is slower.
    case rebuild
    /// Nothing can make it again.
    case never
}

/// A data-driven cleanup target. Adding or removing a target is a one-line change in `CleanupTargetRegistry`.
public struct CleanupTarget: Identifiable, Codable, Sendable, Hashable {
    public let id: String
    public let displayName: String
    public let level: CleanupLevel
    /// Path templates relative to home or absolute. `~` expands to the user home
    /// directory; a `*` stands for any part of one folder name (`Chrome/*/Cache`).
    public let pathTemplates: [String]
    public let category: String
    /// When true, delete directory contents but keep the directory itself.
    public let deletesContentsNotDirectory: Bool
    public let comeback: Comeback
    /// How selected items are removed. Defaults to ordinary file deletion.
    public let action: CleanupAction
    /// When true, items are ALWAYS permanently deleted, never moved to Trash, even
    /// when a Safe-undo clean would otherwise trash them. Required for "Empty Trash":
    /// trashing an item that already lives in the Trash is incoherent (it just shuffles
    /// the file within the Trash and reclaims nothing).
    public let bypassesTrash: Bool
    /// Bundle ID or app name hint shown in UI when the app should be quit first.
    public let requiresAppClosed: String?
    /// Precise bundle identifier for running-app detection (preferred over name).
    public let requiresAppBundleID: String?
    /// When true, paths are resolved dynamically (e.g. iOS DeviceSupport versions, Downloads .dmg).
    public let usesDynamicPaths: Bool
    /// When true, user must pick individual files (Level 3 checklist).
    public let requiresIndividualSelection: Bool
    /// For log targets: only include files older than N days (configured at scan time).
    public let respectsLogAgeThreshold: Bool
    /// When true, user must explicitly opt in (e.g. Docker prune).
    public let requiresExplicitOptIn: Bool
    /// How many folders deep Dusty may look for the part of an item that a running
    /// program uses. 1 leaves the whole item alone. Package stores that hold one folder
    /// per tool go deeper, so one running tool does not lock 20 GB.
    public let inUseDepth: Int
    /// Never touched by a clean that nobody is watching.
    public let attendedOnly: Bool

    public init(
        id: String,
        displayName: String,
        level: CleanupLevel,
        pathTemplates: [String],
        category: String,
        deletesContentsNotDirectory: Bool = false,
        comeback: Comeback = .byItself,
        action: CleanupAction = .files,
        bypassesTrash: Bool = false,
        requiresAppClosed: String? = nil,
        requiresAppBundleID: String? = nil,
        usesDynamicPaths: Bool = false,
        requiresIndividualSelection: Bool = false,
        respectsLogAgeThreshold: Bool = false,
        requiresExplicitOptIn: Bool = false,
        inUseDepth: Int = 1,
        attendedOnly: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.level = level
        self.pathTemplates = pathTemplates
        self.category = category
        self.deletesContentsNotDirectory = deletesContentsNotDirectory
        self.comeback = comeback
        self.action = action
        self.bypassesTrash = bypassesTrash
        self.requiresAppClosed = requiresAppClosed
        self.requiresAppBundleID = requiresAppBundleID
        self.usesDynamicPaths = usesDynamicPaths
        self.requiresIndividualSelection = requiresIndividualSelection
        self.respectsLogAgeThreshold = respectsLogAgeThreshold
        self.requiresExplicitOptIn = requiresExplicitOptIn
        self.inUseDepth = inUseDepth
        self.attendedOnly = attendedOnly
    }

    public var needsUserSelection: Bool {
        requiresIndividualSelection || requiresExplicitOptIn
    }

    /// The name to put in front of a person, translated when a translation exists.
    ///
    /// `displayName` stays English on purpose: it is `Codable`, so it travels in
    /// persisted scan results, and keeping it stable means the deletion log reads
    /// the same on every machine no matter what language the panel is in.
    public var localizedName: String {
        L10n.t("target.\(id)", displayName)
    }

    /// One sentence on what this is, for someone who has never heard of it.
    public var explanation: String {
        L10n.t("about.\(id)", "")
    }
}

public struct ResolvedPath: Identifiable, Codable, Sendable, Hashable {
    public let id: String
    public let path: String
    public let displayName: String
    public let targetID: String
    /// What the disk gets back when this item goes.
    public var estimatedBytes: Int64
    /// What the item occupies. Larger than `estimatedBytes` when it shares storage with
    /// files that stay.
    public var onDiskBytes: Int64
    /// The user's (or the default) choice. An item in use is skipped whatever this says.
    public var isSelected: Bool
    /// The newest write anywhere inside the item. Nil for external commands and for
    /// items the scan could not read.
    public var lastModified: Date?
    /// The program that has this item open right now.
    public var inUseBy: String?
    /// Folders inside the item that a running program uses. The rest can still go.
    public var keptPaths: [String]
    /// Dusty does not know what this folder is, so it neither ticks nor plans it.
    public var isUnknown: Bool

    public init(
        id: String = UUID().uuidString,
        path: String,
        displayName: String,
        targetID: String,
        estimatedBytes: Int64 = 0,
        onDiskBytes: Int64? = nil,
        isSelected: Bool = true,
        lastModified: Date? = nil,
        inUseBy: String? = nil,
        keptPaths: [String] = [],
        isUnknown: Bool = false
    ) {
        self.id = id
        self.path = path
        self.displayName = displayName
        self.targetID = targetID
        self.estimatedBytes = estimatedBytes
        self.onDiskBytes = onDiskBytes ?? estimatedBytes
        self.isSelected = isSelected
        self.lastModified = lastModified
        self.inUseBy = inUseBy
        self.keptPaths = keptPaths
        self.isUnknown = isUnknown
    }

    /// Ticked, and nothing is using it.
    public var willBeCleaned: Bool { isSelected && inUseBy == nil }

    /// Most of the item is shared with files that stay, so it looks bigger than it is.
    public var isMostlyShared: Bool {
        onDiskBytes - estimatedBytes > 100_000_000 && estimatedBytes < onDiskBytes / 2
    }
}

public struct TargetScanResult: Identifiable, Codable, Sendable {
    public let id: String
    public let target: CleanupTarget
    public var resolvedPaths: [ResolvedPath]
    public var totalBytes: Int64
    public var scanErrors: [String]
    /// macOS refused to open part of this target.
    public var needsFullDiskAccess: Bool

    public init(
        target: CleanupTarget,
        resolvedPaths: [ResolvedPath],
        scanErrors: [String] = [],
        needsFullDiskAccess: Bool = false
    ) {
        self.id = target.id
        self.target = target
        self.resolvedPaths = resolvedPaths
        self.totalBytes = resolvedPaths.reduce(0) { $0 + $1.estimatedBytes }
        self.scanErrors = scanErrors
        self.needsFullDiskAccess = needsFullDiskAccess
    }

    public var selectedBytes: Int64 {
        resolvedPaths.filter(\.willBeCleaned).reduce(0) { $0 + $1.estimatedBytes }
    }

    public var selectedCount: Int {
        resolvedPaths.filter(\.willBeCleaned).count
    }

    /// What could go right now: everything no program is using.
    public var availableBytes: Int64 {
        resolvedPaths.filter { $0.inUseBy == nil }.reduce(0) { $0 + $1.estimatedBytes }
    }

    /// Bytes held by each program that keeps part of this target busy.
    public var busyBytes: [String: Int64] {
        resolvedPaths.reduce(into: [:]) { held, path in
            if let program = path.inUseBy { held[program, default: 0] += path.estimatedBytes }
        }
    }

    /// Those programs, the one holding the most first.
    public var usedBy: [String] {
        busyBytes.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.map(\.key)
    }
}

public struct LevelScanResult: Codable, Sendable {
    public let level: CleanupLevel
    public var targetResults: [TargetScanResult]
    public var totalBytes: Int64

    public init(level: CleanupLevel, targetResults: [TargetScanResult]) {
        self.level = level
        self.targetResults = targetResults
        self.totalBytes = targetResults.reduce(0) { $0 + $1.totalBytes }
    }

    public var availableBytes: Int64 {
        targetResults.reduce(0) { $0 + $1.availableBytes }
    }

    public var selectedBytes: Int64 {
        targetResults.reduce(0) { $0 + $1.selectedBytes }
    }

    public var selectedCount: Int {
        targetResults.reduce(0) { $0 + $1.selectedCount }
    }

    public var hasSelection: Bool { selectedCount > 0 }

    /// What a clean of this level would take.
    public var selectedPaths: [ResolvedPath] {
        targetResults.flatMap(\.resolvedPaths).filter(\.willBeCleaned)
    }

    /// Programs to quit for a complete clean: they hold something that is ticked.
    public var runningAppsToQuit: [String] {
        let busy = targetResults.flatMap(\.resolvedPaths).filter(\.isSelected).compactMap(\.inUseBy)
        return Array(Set(busy)).sorted()
    }

    public var needsFullDiskAccess: Bool {
        targetResults.contains(where: \.needsFullDiskAccess)
    }
}

public struct FullScanResult: Codable, Sendable {
    public var levelResults: [CleanupLevel: LevelScanResult]
    public var scannedAt: Date
    public var totalBytes: Int64

    public init(levelResults: [CleanupLevel: LevelScanResult], scannedAt: Date = Date()) {
        self.levelResults = levelResults
        self.scannedAt = scannedAt
        self.totalBytes = levelResults.values.reduce(0) { $0 + $1.totalBytes }
    }

    public var availableBytes: Int64 {
        levelResults.values.reduce(0) { $0 + $1.availableBytes }
    }

    public var targetResults: [TargetScanResult] {
        CleanupLevel.allCases.compactMap { levelResults[$0] }.flatMap(\.targetResults)
    }
}

public struct DeletionEntry: Codable, Sendable, Identifiable {
    public let id: UUID
    public let timestamp: Date
    public let path: String
    public let bytes: Int64
    public let movedToTrash: Bool
    public let dryRun: Bool
    /// Where the item waits while the clean can still be undone: Dusty's own holding
    /// folder, or the Trash for items nothing can make again.
    public let trashedPath: String?
    /// The cleanup target that authorized this deletion. Restore re-validates the
    /// destination against this target's allowlist, so an entry without it (older
    /// log lines, external commands) cannot be restored.
    public let targetID: String?

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        path: String,
        bytes: Int64,
        movedToTrash: Bool,
        dryRun: Bool,
        trashedPath: String? = nil,
        targetID: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.path = path
        self.bytes = bytes
        self.movedToTrash = movedToTrash
        self.dryRun = dryRun
        self.trashedPath = trashedPath
        self.targetID = targetID
    }
}

/// Outcome of a restore pass: how many items moved back, and why the rest did not.
public struct RestoreResult: Sendable {
    public let restoredCount: Int
    public let failures: [(path: String, reason: String)]

    public init(restoredCount: Int, failures: [(path: String, reason: String)]) {
        self.restoredCount = restoredCount
        self.failures = failures
    }
}

public struct DeletionResult: Sendable {
    public let entries: [DeletionEntry]
    public let bytesFreed: Int64
    public let skippedPaths: [(path: String, reason: String)]
    public let freeSpaceBefore: Int64
    public let freeSpaceAfter: Int64
    /// Items that stayed because the disk is so full that nothing can be set aside for
    /// undo. Deleting them at once still works.
    public var pathsWithoutRoomForUndo: [String] = []

    /// The part of `bytesFreed` that only comes back once the Trash is emptied.
    public var bytesInTrash: Int64 {
        entries.filter(\.movedToTrash).reduce(0) { $0 + $1.bytes }
    }

    public init(
        entries: [DeletionEntry],
        bytesFreed: Int64,
        skippedPaths: [(path: String, reason: String)],
        freeSpaceBefore: Int64,
        freeSpaceAfter: Int64
    ) {
        self.entries = entries
        self.bytesFreed = bytesFreed
        self.skippedPaths = skippedPaths
        self.freeSpaceBefore = freeSpaceBefore
        self.freeSpaceAfter = freeSpaceAfter
    }
}

/// Where cleaned items go.
public enum Disposal: Sendable, Hashable {
    /// Deleted at once. For cleans nobody is watching.
    case delete
    /// Moved to Dusty's holding folder, so the clean can be undone until `purge`. With
    /// `trashIrreplaceable`, items that can never be made again go to the Trash instead
    /// and stay there until the user empties it.
    case undoable(trashIrreplaceable: Bool)
    /// Everything goes to the Trash and stays there.
    case trash
}

public struct CleanerOptions: Sendable {
    public var dryRun: Bool
    public var disposal: Disposal
    public var logAgeThresholdDays: Int

    public init(dryRun: Bool = false, disposal: Disposal = .delete, logAgeThresholdDays: Int = 30) {
        self.dryRun = dryRun
        self.disposal = disposal
        self.logAgeThresholdDays = logAgeThresholdDays
    }
}
