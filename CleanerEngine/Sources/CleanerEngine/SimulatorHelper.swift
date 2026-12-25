import Foundation

enum SimulatorHelper {
    struct Device: Sendable, Equatable {
        let udid: String
        let name: String
        let isBooted: Bool
        let isAvailable: Bool
        let lastBooted: Date?
    }

    /// Simulators that are not running, as folders under `base`. When `simctl` does not
    /// answer, nothing is offered: without it Dusty cannot tell which ones are running.
    static func unusedDevices(
        in base: String,
        fileManager: FileManager = .default
    ) -> [(path: String, device: Device)] {
        guard fileManager.isRealDirectory(base) else { return [] }
        return devices().filter { !$0.isBooted && $0.isAvailable }.compactMap { device in
            let path = base + "/" + device.udid
            return fileManager.isRealDirectory(path) ? (path, device) : nil
        }
    }

    static func unavailableDeviceUDIDs() -> [String] {
        devices().filter { !$0.isAvailable }.map(\.udid)
    }

    private static func devices() -> [Device] {
        // simctl can stall when CoreSimulatorService is wedged; a listing query
        // should never hold a scan hostage, so it gets a hard timeout.
        guard let result = ProcessRunner.run("/usr/bin/xcrun", arguments: ["simctl", "list", "devices", "-j"], timeout: 30),
              result.status == 0 else { return [] }
        return parse(Data(result.stdout.utf8))
    }

    static func parse(_ json: Data) -> [Device] {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let runtimes = root["devices"] as? [String: [[String: Any]]] else { return [] }
        let dates = ISO8601DateFormatter()
        return runtimes.flatMap { runtime, list in
            list.compactMap { entry -> Device? in
                guard let udid = entry["udid"] as? String, UUID(uuidString: udid) != nil else { return nil }
                let name = entry["name"] as? String ?? udid
                return Device(
                    udid: udid,
                    name: [name, systemName(runtime)].compactMap { $0 }.joined(separator: ", "),
                    isBooted: (entry["state"] as? String) != "Shutdown",
                    isAvailable: entry["isAvailable"] as? Bool ?? true,
                    lastBooted: (entry["lastBootedAt"] as? String).flatMap(dates.date(from:))
                )
            }
        }
        .sorted { $0.udid < $1.udid }
    }

    /// `com.apple.CoreSimulator.SimRuntime.iOS-26-1` -> `iOS 26.1`
    private static func systemName(_ runtime: String) -> String? {
        guard let last = runtime.split(separator: ".").last else { return nil }
        let parts = last.split(separator: "-")
        guard parts.count > 1 else { return nil }
        return parts[0] + " " + parts.dropFirst().joined(separator: ".")
    }
}
