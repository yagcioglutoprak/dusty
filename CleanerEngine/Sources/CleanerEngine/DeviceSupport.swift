import Foundation

/// Debug symbols Xcode copies from every device it meets, one folder per device model
/// and system version: `iPhone17,1 26.1 (23B85)`, or `17.5.1 (21F90)` from older Xcodes.
enum DeviceSupport {
    static let roots = ["iOS", "watchOS", "tvOS", "visionOS"].map {
        "~/Library/Developer/Xcode/\($0) DeviceSupport"
    }

    /// Everything except the newest version of each device model. Sorting the folder
    /// names as they are would compare model names, and could keep an old iPhone's
    /// symbols while it drops those of the phone on the desk.
    static func outdated(in names: [String]) -> [String] {
        var newest: [String: (name: String, version: [Int])] = [:]
        for name in names.sorted() {
            guard let (model, version) = parse(name) else { continue }
            guard let known = newest[model] else {
                newest[model] = (name, version)
                continue
            }
            if known.version.lexicographicallyPrecedes(version) {
                newest[model] = (name, version)
            }
        }
        // A beta and its release share a version number; the name does not say which one a
        // device runs, so both stay.
        return names.filter { name in
            guard let (model, version) = parse(name), let latest = newest[model] else { return false }
            return version.lexicographicallyPrecedes(latest.version)
        }.sorted()
    }

    /// Nil for a name that does not end in a version, which is then never offered.
    static func parse(_ name: String) -> (model: String, version: [Int])? {
        let words = name.split(separator: " ").filter { !$0.hasPrefix("(") }
        guard let index = words.lastIndex(where: { word in
            let parts = word.split(separator: ".", omittingEmptySubsequences: false)
            return !parts.isEmpty && parts.allSatisfy { Int($0) != nil }
        }) else { return nil }
        let version = words[index].split(separator: ".").compactMap { Int($0) }
        return (words[..<index].joined(separator: " "), version)
    }
}
