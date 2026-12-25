import Foundation

public enum CleanupLevel: Int, CaseIterable, Codable, Sendable, Comparable, Identifiable {
    case safe = 1
    case developer = 2
    case deep = 3

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .safe: return L10n.t("level.safe.title", "Safe to clean")
        case .developer: return L10n.t("level.developer.title", "Developer files")
        case .deep: return L10n.t("level.deep.title", "You decide")
        }
    }

    public var subtitle: String {
        switch self {
        case .safe:
            return L10n.t("level.safe.subtitle", "Your apps make these again on their own.")
        case .developer:
            return L10n.t("level.developer.subtitle", "Downloaded or built again when you need it.")
        case .deep:
            return L10n.t("level.deep.subtitle", "Large things only you can judge. Nothing is ticked.")
        }
    }

    public static func < (lhs: CleanupLevel, rhs: CleanupLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}
