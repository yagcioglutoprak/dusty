import AppKit

/// Turns a cache folder's name into the app a person knows: `com.spotify.client` is
/// Spotify, with its icon.
@MainActor
enum AppNames {
    struct App {
        let name: String
        let icon: NSImage
    }

    private static var known: [String: App?] = [:]

    /// Nil when no installed app goes by this identifier.
    static func app(forFolder name: String) -> App? {
        if let cached = known[name] { return cached }
        let found = lookUp(name)
        known[name] = .some(found)
        return found
    }

    private static func lookUp(_ name: String) -> App? {
        var parts = name.split(separator: ".")
        // com.example.app.ShipIt and com.example.app.helper belong to com.example.app.
        while parts.count >= 3 {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: parts.joined(separator: ".")) {
                return App(
                    name: FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""),
                    icon: NSWorkspace.shared.icon(forFile: url.path))
            }
            parts.removeLast()
        }
        return nil
    }

    /// The icon of an installed app with this name, for "Slack: Code Cache".
    static func icon(named name: String) -> NSImage? {
        let key = "name:" + name
        if let cached = known[key] { return cached?.icon }
        let path = ["/Applications/\(name).app", NSHomeDirectory() + "/Applications/\(name).app"]
            .first { FileManager.default.fileExists(atPath: $0) }
        let app = path.map { App(name: name, icon: NSWorkspace.shared.icon(forFile: $0)) }
        known[key] = .some(app)
        return app?.icon
    }
}
