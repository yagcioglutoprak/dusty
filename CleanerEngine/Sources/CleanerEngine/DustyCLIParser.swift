import Foundation

public struct ParsedArgs: Equatable {
    public var command: String
    public var level: String?
    public var json = false
    public var yes = false
    public var dryRun = false
    public var trash = false
    /// `memory --top N`: how many apps to list.
    public var top: Int?
    /// `free 20GB`: how much space is needed, in bytes.
    public var amount: Int64?
}

public func parseArgs(_ args: [String]) -> ParsedArgs? {
    guard let command = args.first, !command.hasPrefix("-") || command == "--version" else { return nil }
    var parsed = ParsedArgs(command: command == "--version" ? "version" : command)
    var rest = args.dropFirst()
    if command == "free" {
        guard let bytes = rest.first.flatMap(parseAmount) else { return nil }
        parsed.amount = bytes
        rest = rest.dropFirst()
    }
    while let arg = rest.first {
        rest = rest.dropFirst()
        switch arg {
        case "--level", "-l":
            guard let value = rest.first, !value.hasPrefix("-") else { return nil }
            rest = rest.dropFirst()
            parsed.level = value
        case "--json": parsed.json = true
        case "--yes", "-y": parsed.yes = true
        case "--dry-run", "-n": parsed.dryRun = true
        case "--trash", "-t": parsed.trash = true
        case "--top":
            guard let value = rest.first, let count = Int(value), count > 0 else { return nil }
            rest = rest.dropFirst()
            parsed.top = count
        default: return nil
        }
    }
    return parsed
}

public func levels(from name: String?, defaultAll: Bool) -> Set<CleanupLevel>? {
    switch (name ?? (defaultAll ? "all" : "safe")).lowercased() {
    case "all": return Set(CleanupLevel.allCases)
    case "safe", "1": return [.safe]
    case "developer", "dev", "2": return [.developer]
    case "deep", "3": return [.deep]
    default: return nil
    }
}

/// "20GB", "20 gb", "1.5TB", "500MB". A bare number means gigabytes. Decimal units, the
/// way macOS shows disk space.
public func parseAmount(_ text: String) -> Int64? {
    let cleaned = text.uppercased().replacingOccurrences(of: ",", with: ".").filter { !$0.isWhitespace }
    let number = cleaned.prefix { $0.isNumber || $0 == "." }
    let units: [String: Double] = ["": 1e9, "GB": 1e9, "G": 1e9, "MB": 1e6, "M": 1e6, "TB": 1e12, "T": 1e12]
    guard let value = Double(number), value > 0, value < 1e6,
          let unit = units[String(cleaned.dropFirst(number.count))] else { return nil }
    return Int64(value * unit)
}
