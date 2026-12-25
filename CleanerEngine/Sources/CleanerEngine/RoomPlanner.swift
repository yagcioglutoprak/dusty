import Foundation

/// Picks what to clean when somebody needs a certain amount of space.
///
/// Items are taken in the order of least regret: first what an app fills again on its
/// own, then what was not used for a long time and can be downloaded or built again, then
/// what was used lately. Items nothing can make again are never picked. They are
/// suggested when the rest is not enough, and somebody has to choose them by hand.
public enum RoomPlanner {
    public struct Plan: Sendable {
        public let goal: Int64
        /// The items to clean, by `ResolvedPath.id`.
        public let picked: Set<String>
        public let pickedBytes: Int64
        /// Large items that could fill the gap, for a person to decide on. Empty when the
        /// goal is met.
        public let suggestions: [ResolvedPath]

        public var isEnough: Bool { pickedBytes >= goal }
        public var missingBytes: Int64 { max(0, goal - pickedBytes) }
    }

    /// Below this a suggestion is not worth reading.
    static let minimumSuggestionBytes: Int64 = 100_000_000
    static let maxSuggestions = 5
    static let trashAgeDays = 30.0

    /// Without a person to look at the list (`dusty free --yes`), pass
    /// `includingManualPicks: false`: targets that need a pick by hand are then left out.
    public static func plan(
        goal: Int64, in scan: FullScanResult, now: Date = Date(), includingManualPicks: Bool = true
    ) -> Plan {
        var candidates: [(item: ResolvedPath, regret: Int)] = []
        var byHand: [ResolvedPath] = []
        for result in scan.targetResults {
            for item in result.resolvedPaths where item.inUseBy == nil && item.estimatedBytes > 0 {
                if includingManualPicks || !result.target.needsUserSelection,
                   let regret = regret(item, of: result.target, now: now) {
                    candidates.append((item, regret))
                } else {
                    byHand.append(item)
                }
            }
        }
        // Among equals the largest first: fewer things to clean for the same space.
        candidates.sort { a, b in
            if a.regret != b.regret { return a.regret < b.regret }
            if a.item.estimatedBytes != b.item.estimatedBytes { return a.item.estimatedBytes > b.item.estimatedBytes }
            return a.item.path < b.item.path
        }

        var picked: [(item: ResolvedPath, regret: Int)] = []
        var total: Int64 = 0
        for candidate in candidates {
            guard total < goal else { break }
            picked.append(candidate)
            total += candidate.item.estimatedBytes
        }
        // The last item can be large enough to make others unnecessary. Walk back from
        // the most regretted and drop what the goal does not need. Items nobody would
        // miss stay in: leaving them out saves no trouble.
        for candidate in picked.reversed()
        where candidate.regret >= 2 && total - candidate.item.estimatedBytes >= goal {
            picked.removeAll { $0.item.id == candidate.item.id }
            total -= candidate.item.estimatedBytes
        }

        let suggestions = total >= goal ? [] : byHand
            .filter { $0.estimatedBytes >= minimumSuggestionBytes }
            .sorted { $0.estimatedBytes > $1.estimatedBytes }
            .prefix(maxSuggestions)
        return Plan(goal: goal, picked: Set(picked.map(\.item.id)), pickedBytes: total, suggestions: Array(suggestions))
    }

    /// The most space a plan could reach without asking anybody.
    public static func reachableBytes(in scan: FullScanResult, now: Date = Date()) -> Int64 {
        scan.targetResults.reduce(0) { total, result in
            total + result.resolvedPaths
                .filter { $0.inUseBy == nil && regret($0, of: result.target, now: now) != nil }
                .reduce(0) { $0 + $1.estimatedBytes }
        }
    }

    /// How much somebody would mind, from 0. Nil when only a person can decide.
    static func regret(_ item: ResolvedPath, of target: CleanupTarget, now: Date) -> Int? {
        guard !target.requiresExplicitOptIn, !item.isUnknown else { return nil }
        let idleDays = item.lastModified.map { now.timeIntervalSince($0) / 86400 } ?? 0
        switch target.comeback {
        case .byItself: return 0
        case .never:
            // It was thrown away once already, longer ago than the 30 days after which
            // macOS itself offers to empty the Trash.
            return target.id == "empty-trash" && idleDays >= trashAgeDays ? 1 : nil
        case .download, .rebuild:
            let effort = target.comeback == .rebuild ? 1 : 0
            switch idleDays {
            case 60...: return 2 + effort
            case 14...: return 4 + effort
            default: return 6 + effort
            }
        }
    }
}
