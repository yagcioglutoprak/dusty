import Foundation

/// A scan-derived observation worth surfacing: leftover data from an uninstalled
/// tool, or a big cache nothing has touched in months. Advisories never select or
/// delete anything; they point, the user decides.
public struct Advisory: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    public let detail: String
    /// The cleanup target the advisory points at, so the UI can jump to it.
    public let targetID: String
    public let bytes: Int64

    public init(id: String, title: String, detail: String, targetID: String, bytes: Int64) {
        self.id = id
        self.title = title
        self.detail = detail
        self.targetID = targetID
        self.bytes = bytes
    }
}

/// Reads a finished scan and flags what a person would spot: data left behind by
/// tools that are no longer installed, and large caches that have sat untouched for
/// months. Injected directories keep it fully testable without a real /Applications.
public struct SmartAdvisor: @unchecked Sendable {
    private let fileManager: FileManager
    private let applicationsDirectories: [String]
    private let binaryDirectories: [String]

    /// Caches below this size are not worth an advisory.
    public static let minimumAdvisoryBytes: Int64 = 500_000_000
    /// A Safe/Developer cache untouched this long is a "nothing is using this" signal.
    public static let staleCacheDays = 60

    public init(
        fileManager: FileManager = .default,
        applicationsDirectories: [String] = ["/Applications", NSHomeDirectory() + "/Applications"],
        binaryDirectories: [String] = ["/usr/local/bin", "/opt/homebrew/bin"]
    ) {
        self.fileManager = fileManager
        self.applicationsDirectories = applicationsDirectories
        self.binaryDirectories = binaryDirectories
    }

    public func advisories(for scan: FullScanResult, now: Date = Date()) -> [Advisory] {
        var found: [Advisory] = []

        for result in scan.targetResults {
            if let orphan = orphanAdvisory(for: result) {
                found.append(orphan)
            } else if let stale = staleCacheAdvisory(for: result, now: now) {
                found.append(stale)
            }
        }
        return found.sorted { $0.bytes > $1.bytes }
    }

    // MARK: - Orphaned tool data

    /// Which targets belong to which uninstallable tool, and how to spot the tool.
    /// Only tools whose absence is cheap and unambiguous to detect are listed.
    private func orphanAdvisory(for result: TargetScanResult) -> Advisory? {
        guard result.totalBytes >= Self.minimumAdvisoryBytes else { return nil }

        let check: (tool: String, installed: Bool)?
        switch result.target.id {
        case "xcode-derived-data", "xcode-previews", "xcode-device-support", "core-simulator-caches", "xcode-archives":
            check = ("Xcode", appInstalled(named: "Xcode"))
        case "ollama-models":
            check = ("Ollama", appInstalled(named: "Ollama") || binaryInstalled(named: "ollama"))
        case "jetbrains-cache":
            check = (L10n.t("advisory.tool.jetbrains", "a JetBrains IDE"), jetBrainsInstalled())
        case "unity-cache":
            check = ("Unity", appInstalled(named: "Unity") || applicationsDirectories.contains { directoryExists($0 + "/Unity") })
        default:
            check = nil
        }

        guard let check, !check.installed else { return nil }
        return Advisory(
            id: "orphan-\(result.target.id)",
            title: L10n.f("advisory.orphan.title", "%@ left behind", result.target.localizedName),
            detail: L10n.f(
                "advisory.orphan.detail",
                "%1$@ does not appear to be installed anymore, but %2$@ of its data is still on disk.",
                check.tool,
                DiskSpaceMonitor.formatBytes(result.totalBytes)
            ),
            targetID: result.target.id,
            bytes: result.totalBytes
        )
    }

    // MARK: - Untouched caches

    private func staleCacheAdvisory(for result: TargetScanResult, now: Date) -> Advisory? {
        guard result.totalBytes >= Self.minimumAdvisoryBytes else { return nil }
        // Only what comes back: age says nothing about installers or archives.
        guard result.target.comeback != .never, !result.target.requiresExplicitOptIn else { return nil }

        guard let newest = result.resolvedPaths.compactMap(\.lastModified).max() else { return nil }
        let days = Int(now.timeIntervalSince(newest) / 86400)
        guard days >= Self.staleCacheDays else { return nil }

        return Advisory(
            id: "stale-\(result.target.id)",
            title: L10n.f(
                "advisory.stale.title",
                "%1$@ untouched for %2$d days",
                result.target.localizedName,
                days
            ),
            detail: L10n.f(
                "advisory.stale.detail",
                "Nothing has written to this cache since %1$@. %2$@ would regenerate only if something needs it.",
                Self.dayFormatter.string(from: newest),
                DiskSpaceMonitor.formatBytes(result.totalBytes)
            ),
            targetID: result.target.id,
            bytes: result.totalBytes
        )
    }

    // MARK: - Installed-tool checks

    private func appInstalled(named name: String) -> Bool {
        installedApps.contains { $0.hasPrefix(name) }
    }

    private func binaryInstalled(named name: String) -> Bool {
        binaryDirectories.contains { fileManager.fileExists(atPath: "\($0)/\(name)") }
    }

    private func directoryExists(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        return fileManager.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
    }

    private func jetBrainsInstalled() -> Bool {
        let ideNames = [
            "IntelliJ", "PyCharm", "WebStorm", "PhpStorm", "CLion", "GoLand",
            "Rider", "RubyMine", "DataGrip", "AppCode", "Android Studio", "Fleet"
        ]
        return installedApps.contains { app in ideNames.contains { app.hasPrefix($0) } }
    }

    private var installedApps: [String] {
        applicationsDirectories
            .flatMap { (try? fileManager.contentsOfDirectory(atPath: $0)) ?? [] }
            .filter { $0.hasSuffix(".app") }
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()
}
