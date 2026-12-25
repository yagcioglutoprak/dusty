import Foundation

/// Sizes for the engine: a `TreeMeasurer` with an optional cache in front of it.
public struct SizeCalculator: Sendable {
    private let cache: SizeCache?

    public init(cache: SizeCache? = nil) {
        self.cache = cache
    }

    /// Measure many items at once, results in input order.
    ///
    /// With `.cached`, a folder whose date did not change since it was last measured is
    /// not read again. `.fresh` always reads, for numbers somebody is about to act on.
    func measure(
        _ paths: [String],
        policy: SizeCachePolicy = .fresh,
        isCancelled: @escaping @Sendable () -> Bool = { false },
        onItem: (@Sendable (Int, TreeMeasure) -> Void)? = nil
    ) -> [TreeMeasure] {
        var results = [TreeMeasure](repeating: TreeMeasure(), count: paths.count)
        var toRead: [Int] = []
        for (index, path) in paths.enumerated() {
            if policy == .cached, let cache, let known = cache.validMeasure(for: path, currentMtime: Self.modificationDate(path)) {
                results[index] = known
                onItem?(index, known)
            } else {
                toRead.append(index)
            }
        }
        let threads = policy == .cached ? TreeMeasurer.backgroundThreads : TreeMeasurer.interactiveThreads
        let indices = toRead
        let measured = TreeMeasurer(threadCount: threads).measure(
            indices.map { paths[$0] },
            isCancelled: isCancelled,
            onItem: { position, measure in onItem?(indices[position], measure) }
        )
        // A cancelled walk leaves partial totals; never remember those.
        let isComplete = !isCancelled()
        for (position, index) in indices.enumerated() {
            results[index] = measured[position]
            if isComplete {
                cache?.record(measured[position], for: paths[index], mtime: Self.modificationDate(paths[index]))
            }
        }
        return results
    }

    /// Bytes the disk gets back when `path` is deleted.
    public func reclaimableSize(at path: String, policy: SizeCachePolicy = .fresh) -> Int64 {
        measure([path], policy: policy)[0].reclaimableBytes
    }

    private static func modificationDate(_ path: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }
}
