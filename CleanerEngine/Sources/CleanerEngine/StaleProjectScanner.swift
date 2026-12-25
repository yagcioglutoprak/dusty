import Foundation

/// A build folder inside a project nobody has touched for a while: a node_modules three
/// renames ago, a Cargo target from an abandoned experiment. These hide gigabytes
/// because they sit outside every cache folder a cleaner normally looks at.
public struct StaleProjectArtifact: Codable, Sendable, Hashable {
    /// The build folder itself (the thing that would be deleted).
    public let path: String
    /// The project, for display: "my-app", or "my-app/packages/web" inside a monorepo.
    public let projectName: String
    /// The build folder's name ("node_modules", "target", ".venv").
    public let artifactName: String
    /// Newest write in the project, its build folders included at their top.
    public let lastActivity: Date

    public init(path: String, projectName: String, artifactName: String, lastActivity: Date) {
        self.path = path
        self.projectName = projectName
        self.artifactName = artifactName
        self.lastActivity = lastActivity
    }
}

/// Finds build folders in projects that have not been touched for `thresholdDays`.
///
/// A folder only counts when the file of the tool that makes it sits right next to it, so
/// a folder somebody happened to call "target" or "build" is never offered. A project is
/// old only when every file in it is old: one edit anywhere, at any depth, keeps it. So
/// does a build folder that was filled again lately, because somebody runs that project.
///
/// Documents and Desktop are not scanned: they are prohibited paths for the whole
/// engine, and that stays absolute.
public enum StaleProjectScanner {
    /// Where projects usually live. All of these are optional; missing roots are
    /// skipped silently.
    public static let scanRootTemplates = [
        "~/Developer", "~/Projects", "~/projects", "~/Code", "~/code",
        "~/dev", "~/src", "~/repos", "~/git", "~/work", "~/workspace", "~/Sites"
    ]

    /// A project counts as stale when nothing in it (outside build folders) was
    /// written for this long.
    public static let defaultThresholdDays = 30

    /// How deep below a scan root project folders are looked for (root/client/project = 3).
    private static let maxDiscoveryDepth = 3
    /// How deep inside a project other packages are looked for (packages/apps/web = 3).
    private static let maxPackageDepth = 4
    /// Entries read per project before giving up. A project too large to check in full
    /// is treated as active: Dusty does not guess about source code.
    private static let maxEntriesPerProject = 200_000

    /// Manifest file -> the folders next to it that the tool can make again.
    /// Only unambiguous, tool-owned names are listed. "dist" and "vendor" are left out
    /// on purpose: both can hold hand-written or hand-patched code.
    private static let artifactsByMarker: [String: [String]] = {
        let node = ["node_modules", ".next", ".nuxt", ".turbo", ".svelte-kit", ".parcel-cache", ".angular", ".expo"]
        let python = [".venv", "venv", ".tox", ".nox", ".mypy_cache", ".pytest_cache", ".ruff_cache"]
        let gradle = ["build", ".gradle"]
        return [
            "package.json": node,
            "Cargo.toml": ["target"],
            "pom.xml": ["target"],
            "pyproject.toml": python,
            "requirements.txt": python,
            "setup.py": python,
            "tox.ini": python,
            "Podfile": ["Pods"],
            "Package.swift": [".build"],
            "pubspec.yaml": ["build", ".dart_tool"],
            "build.gradle": gradle,
            "build.gradle.kts": gradle,
            "mix.exs": ["_build", "deps"],
            "build.zig": [".zig-cache", "zig-cache"],
            "stack.yaml": [".stack-work"],
            "cabal.project": ["dist-newstyle"],
            "elm.json": ["elm-stuff"],
        ]
    }()

    public static func staleArtifacts(
        scanRoots: [String],
        fileManager: FileManager = .default,
        now: Date = Date(),
        thresholdDays: Int = defaultThresholdDays
    ) -> [StaleProjectArtifact] {
        let cutoff = now.addingTimeInterval(-Double(thresholdDays) * 86400)
        var artifacts: [StaleProjectArtifact] = []
        // On the default, case-insensitive volume ~/Code and ~/code are one folder.
        var seen: Set<FolderID> = []
        for root in scanRoots {
            guard let id = FolderID(root), seen.insert(id).inserted else { continue }
            findProjects(in: root, depth: 0, cutoff: cutoff, into: &artifacts)
        }
        return artifacts.sorted { $0.path < $1.path }
    }

    /// The project a build folder belongs to: the outermost folder below a scan root that
    /// holds a manifest or a repository. The folder's parent when there is none.
    static func project(of artifact: String, scanRoots: [String]) -> String {
        let parent = (artifact as NSString).deletingLastPathComponent
        guard let root = scanRoots.first(where: { CleanupScope.path(parent, isInside: $0) }) else { return parent }
        var folder = String(parent.prefix(root.count))
        var rest = parent.dropFirst(root.count).split(separator: "/")[...]
        while true {
            let names = (TreeMeasurer.list(folder) ?? []).map(\.name)
            if names.contains(where: { $0 == ".git" || artifactsByMarker[$0] != nil }) { return folder }
            guard let next = rest.popFirst() else { return parent }
            folder += "/" + next
        }
    }

    private struct FolderID: Hashable {
        let device: dev_t
        let file: ino_t

        init?(_ path: String) {
            var info = stat()
            guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return nil }
            device = info.st_dev
            file = info.st_ino
        }
    }

    private static func findProjects(
        in path: String,
        depth: Int,
        cutoff: Date,
        into artifacts: inout [StaleProjectArtifact]
    ) {
        guard !Task.isCancelled, depth <= maxDiscoveryDepth,
              let entries = TreeMeasurer.list(path) else { return }
        let isProject = entries.contains { $0.name == ".git" || artifactsByMarker[$0.name] != nil }
        if isProject {
            artifacts += staleArtifacts(inProject: path, cutoff: cutoff)
            return
        }
        for entry in entries where entry.kind == .folder && !entry.name.hasPrefix(".") {
            findProjects(in: path + "/" + entry.name, depth: depth + 1, cutoff: cutoff, into: &artifacts)
        }
    }

    /// The build folders of one project, its nested packages included, or nothing when
    /// any file outside them is newer than `cutoff`.
    private static func staleArtifacts(inProject root: String, cutoff: Date) -> [StaleProjectArtifact] {
        // Git touches these with every commit, checkout and stage. Checking them first
        // settles most active projects without reading a single source folder.
        var newest = Date.distantPast
        for name in [".git/index", ".git/HEAD", ".git/logs/HEAD"] {
            newest = max(newest, modificationDate(root + "/" + name) ?? .distantPast)
        }
        guard newest < cutoff else { return [] }

        var found: [(path: String, project: String, name: String)] = []
        var folders: [(path: String, depth: Int)] = [(root, 0)]
        var entriesRead = 0
        while let folder = folders.popLast() {
            guard !Task.isCancelled, let entries = TreeMeasurer.list(folder.path) else { return [] }
            entriesRead += entries.count
            guard entriesRead <= maxEntriesPerProject else { return [] }

            var artifactNames: Set<String> = []
            for entry in entries { artifactNames.formUnion(artifactsByMarker[entry.name] ?? []) }
            // A Unity project has no manifest file, but always these two folders.
            if Set(entries.map(\.name)).isSuperset(of: ["Assets", "ProjectSettings"]) { artifactNames.insert("Library") }
            for entry in entries {
                let path = folder.path + "/" + entry.name
                // The same name without its manifest is somebody's own folder: a "build"
                // with hand-written scripts counts as source like everything else.
                if artifactNames.contains(entry.name), isWhatItClaims(path, name: entry.name) {
                    // A link could lead anywhere, so only a real folder is offered.
                    guard entry.kind == .folder else { continue }
                    newest = max(newest, lastFilled(path, own: entry.modified))
                    guard newest < cutoff else { return [] }
                    if folder.depth <= maxPackageDepth {
                        found.append((path, displayName(of: folder.path, in: root), entry.name))
                    }
                    continue
                }
                if entry.name == ".git" { continue }
                // Finder rewrites .DS_Store when somebody only looks at a folder.
                if entry.name == ".DS_Store" { continue }
                newest = max(newest, entry.modified)
                guard newest < cutoff else { return [] }
                if entry.kind == .folder { folders.append((path, folder.depth + 1)) }
            }
        }
        // Every entry may be gone (an empty project): the folder's own date then decides.
        if newest == .distantPast { newest = modificationDate(root) ?? Date() }
        guard newest < cutoff else { return [] }
        return found.map {
            StaleProjectArtifact(path: $0.path, projectName: $0.project, artifactName: $0.name, lastActivity: newest)
        }
    }

    /// A virtual environment always carries `pyvenv.cfg`; a folder of somebody's own
    /// that is called "venv" does not.
    private static func isWhatItClaims(_ path: String, name: String) -> Bool {
        guard name == "venv" || name == ".venv" else { return true }
        return modificationDate(path + "/pyvenv.cfg") != nil
    }

    /// The newest write at the top of a build folder. Installers and compilers leave one
    /// there each time they run, and reading the whole tree would take too long.
    private static func lastFilled(_ path: String, own: Date) -> Date {
        (TreeMeasurer.list(path) ?? []).filter { $0.name != ".DS_Store" }.reduce(own) { max($0, $1.modified) }
    }

    private static func displayName(of folder: String, in root: String) -> String {
        (root as NSString).lastPathComponent + folder.dropFirst(root.count)
    }

    private static func modificationDate(_ path: String) -> Date? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec))
    }
}
