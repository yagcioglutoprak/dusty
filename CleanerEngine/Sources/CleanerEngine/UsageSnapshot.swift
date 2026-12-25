import Darwin
import Foundation

/// Which files running programs are using, taken in one pass over the process list.
///
/// A cleaner that only knows a handful of apps by name deletes the cache of every other
/// app while it runs. Asking the system which files are open covers all of them,
/// including command line tools started straight out of a package cache.
///
/// Only the user's own processes can be read. System daemons run by root are not
/// covered, and do not keep their files in the home folder.
public struct UsageSnapshot: Sendable {
    struct Claim: Sendable {
        let path: String
        let program: String
        /// Lowercased for comparing, because the default macOS volume ignores case.
        let key: String

        init(path: String, program: String) {
            self.path = path
            self.program = program
            self.key = path.lowercased()
        }
    }

    /// Sorted by key, so "is anything inside this folder open" is a binary search.
    private let claims: [Claim]
    /// Bundle identifiers of running apps, with the name to show for each.
    private let runningApps: [String: String]
    /// False when the process list could not be read. Nothing looks busy then, so nothing
    /// may be deleted.
    let isReliable: Bool

    init(claims: [Claim], runningApps: [String: String], isReliable: Bool = true) {
        self.isReliable = isReliable
        self.claims = claims.sorted { $0.key < $1.key }
        self.runningApps = Dictionary(
            runningApps.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { first, _ in first })
    }

    public static let none = UsageSnapshot(claims: [], runningApps: [:])

    /// The name of a running app, by bundle identifier.
    func runningApp(bundleID: String) -> String? {
        runningApps[bundleID.lowercased()]
    }

    /// The program using something at or inside `path`, which must have its symbolic
    /// links resolved: the system reports real locations.
    func program(using path: String) -> String? {
        firstClaim(in: path.lowercased())?.program
    }

    /// The parts of `path`, up to `depth` folders down, that hold something in use.
    func busyParts(of path: String, depth: Int) -> [String] {
        let level = path.split(separator: "/").count
        var parts: Set<String> = []
        for claim in claims(in: path.lowercased()) {
            let inside = claim.path.split(separator: "/").dropFirst(level).prefix(depth)
            // The item itself is open (a program's working folder): all of it is busy.
            guard !inside.isEmpty else { return [path] }
            parts.insert(path + "/" + inside.joined(separator: "/"))
        }
        return parts.sorted()
    }

    private func firstClaim(in root: String) -> Claim? {
        let index = lowerBound(root)
        if index < claims.count, claims[index].key == root { return claims[index] }
        let inside = lowerBound(root + "/")
        guard inside < claims.count, claims[inside].key.hasPrefix(root + "/") else { return nil }
        return claims[inside]
    }

    private func claims(in root: String) -> [Claim] {
        let exact = claims[lowerBound(root)...].prefix { $0.key == root }
        let inside = claims[lowerBound(root + "/")...].prefix { $0.key.hasPrefix(root + "/") }
        return Array(exact) + Array(inside)
    }

    private func lowerBound(_ key: String) -> Int {
        var low = 0
        var high = claims.count
        while low < high {
            let middle = (low + high) / 2
            if claims[middle].key < key { low = middle + 1 } else { high = middle }
        }
        return low
    }
}

// MARK: - Taking the snapshot

public extension UsageSnapshot {
    /// Read every process the user owns: its program file, its folder, the files it has
    /// open, and any path on its command line. The last one matters for scripts: a tool
    /// started by `npx` or `uvx` runs `node` or `python`, and only its arguments say
    /// that it lives in a package cache.
    static func take(home: String = NSHomeDirectory()) -> UsageSnapshot {
        let home = Paths.resolved(home).lowercased() + "/"
        var claims: [String: String] = [:]
        var apps: [String: String] = [:]
        var bundles: [String: (id: String, name: String)?] = [:]

        let pids = processIDs()
        for pid in pids {
            // Empty when the program's file was replaced by an update while it runs. The
            // process still has its files open, so it still counts.
            let program = programPath(pid) ?? ""
            var name = program.isEmpty ? processName(pid) : (program as NSString).lastPathComponent
            if program.hasPrefix("/System/") || program.hasPrefix("/usr/") || program.hasPrefix("/Library/Apple/") {
                name = "macOS"
            }
            if let bundlePath = outermostApp(in: program) {
                let bundle = bundles[bundlePath] ?? {
                    let found = readBundle(bundlePath)
                    bundles[bundlePath] = .some(found)
                    return found
                }()
                if let bundle {
                    apps[bundle.id] = bundle.name
                    // Safari and Photos live in /System too, but people know their names.
                    let isSystemPart = name == "macOS" && !bundlePath.hasPrefix("/System/Applications/")
                        && !bundlePath.hasPrefix("/System/Cryptexes/")
                    if !isSystemPart { name = bundle.name }
                }
            } else if name.split(separator: ".").count > 2 {
                // com.apple.CoreSimulator.CoreSimulatorService -> CoreSimulatorService
                name = name.split(separator: ".").last.map(String.init) ?? name
            }

            var paths = [program]
            paths.append(contentsOf: openFiles(pid))
            paths.append(contentsOf: argumentPaths(pid))
            // Anything outside the home folder can never be a cleanup item in use.
            for path in paths where claims[path] == nil && path.lowercased().hasPrefix(home) {
                claims[path] = name
            }
        }
        return UsageSnapshot(
            claims: claims.map { Claim(path: $0.key, program: $0.value) },
            runningApps: apps,
            isReliable: pids.contains(getpid())
        )
    }

    private static func processIDs() -> [pid_t] {
        let needed = proc_listallpids(nil, 0)
        guard needed > 0 else { return [] }
        // Processes start while we ask; leave room for some more.
        var pids = [pid_t](repeating: 0, count: Int(needed) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return count > 0 ? pids.prefix(Int(count)).filter { $0 > 0 } : []
    }

    private static func programPath(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? string(buffer) : nil
    }

    private static func processName(_ pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 256)
        return proc_name(pid, &buffer, UInt32(buffer.count)) > 0 ? string(buffer) : "macOS"
    }

    private static func openFiles(_ pid: pid_t) -> [String] {
        var paths: [String] = []

        var folders = proc_vnodepathinfo()
        let folderSize = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        if proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &folders, folderSize) == folderSize {
            paths.append(string(tuple: folders.pvi_cdir.vip_path))
        }

        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return paths }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / stride + 16)
        let filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &descriptors, Int32(descriptors.count * stride))
        guard filled > 0 else { return paths }

        let infoSize = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
        for descriptor in descriptors.prefix(Int(filled) / stride)
        where descriptor.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
            var info = vnode_fdinfowithpath()
            let size = proc_pidfdinfo(pid, descriptor.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, infoSize)
            if size == infoSize { paths.append(string(tuple: info.pvip.vip_path)) }
        }
        return paths
    }

    /// Absolute paths among a process's arguments. The environment that follows them in
    /// the same buffer is not read.
    private static func argumentPaths(_ pid: pid_t) -> [String] {
        var name = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }

        let count = buffer.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        // Layout: argument count, program path, padding, then the arguments.
        var index = MemoryLayout<Int32>.size
        while index < size, buffer[index] != 0 { index += 1 }
        while index < size, buffer[index] == 0 { index += 1 }

        var paths: [String] = []
        for _ in 0..<max(0, count) {
            guard index < size else { break }
            let start = index
            while index < size, buffer[index] != 0 { index += 1 }
            // "/path" or "--user-data-dir=/path".
            let argument = String(decoding: buffer[start..<index], as: UTF8.self)
            if argument.hasPrefix("/") {
                paths.append(argument)
            } else if let range = argument.range(of: "=/") {
                paths.append(String(argument[argument.index(after: range.lowerBound)...]))
            }
            index += 1
        }
        return paths
    }

    /// `/Applications/Foo.app` for any program inside it, helpers included.
    private static func outermostApp(in path: String) -> String? {
        guard let range = path.range(of: ".app/") else { return nil }
        return String(path[..<range.lowerBound]) + ".app"
    }

    private static func readBundle(_ path: String) -> (id: String, name: String)? {
        guard let bundle = Bundle(path: path), let id = bundle.bundleIdentifier else { return nil }
        let name = (path as NSString).lastPathComponent
        return (id, (name as NSString).deletingPathExtension)
    }

    private static func string(_ buffer: [CChar]) -> String {
        buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
    }

    private static func string<T>(tuple: T) -> String {
        withUnsafeBytes(of: tuple) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}
