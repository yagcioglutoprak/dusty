import Foundation
import CleanerEngine

/// Keeps `RefillHistory` between launches.
@MainActor
final class RefillStore {
    static let shared = RefillStore()

    private static let key = "refillHistory"
    private(set) var history: RefillHistory

    private init() {
        let data = UserDefaults.standard.data(forKey: Self.key)
        history = data.flatMap { try? JSONDecoder().decode(RefillHistory.self, from: $0) } ?? RefillHistory()
    }

    func record(_ result: DeletionResult) {
        history.record(result)
        if let data = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}
