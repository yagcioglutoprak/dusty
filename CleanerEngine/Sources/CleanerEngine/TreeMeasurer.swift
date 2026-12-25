import Darwin
import Foundation

/// What one item on disk weighs.
public struct TreeMeasure: Sendable, Equatable {
    /// Blocks the item occupies, the figure Finder and `du` show.
    public var allocatedBytes: Int64 = 0
    /// Bytes the disk gets back when the item is deleted. Lower than
    /// `allocatedBytes` when files share their blocks with something outside the item
    /// (APFS clones, hard links): deleting one side of a pair frees nothing.
    public var reclaimableBytes: Int64 = 0
    public var fileCount = 0
    /// Newest write to any file inside. Unlike a folder's own date, this moves when a
    /// deeply nested file changes.
    public var newestModification: Date?
    /// Folders macOS refused to open, so the figure is a lower bound.
    public var deniedCount = 0

    public init() {}
}

/// Measures many items at once, one directory per task, on a small pool of threads.
///
/// `getattrlistbulk` returns the size, link count and clone count of a whole folder in
/// one system call. That makes this several times faster than `FileManager`'s
/// enumerator, and it answers the question a cleaner has to get right: not how big an
/// item looks, but how much deleting it gives back.
///
/// Symbolic links are never followed and other volumes mounted inside are never entered.
public struct TreeMeasurer: Sendable {
    private let threadCount: Int

    public init(threadCount: Int = TreeMeasurer.interactiveThreads) {
        self.threadCount = max(1, threadCount)
    }

    /// Metadata reads scale with cores up to about eight, then only add heat.
    public static let interactiveThreads = min(8, max(2, ProcessInfo.processInfo.activeProcessorCount))
    /// A scan nobody is waiting for stays out of the way.
    public static let backgroundThreads = 2

    public func measure(_ path: String) -> TreeMeasure {
        measure([path])[0]
    }

    /// Results come back in input order. `onItem` runs on a worker thread as each item
    /// finishes, in no particular order.
    public func measure(
        _ paths: [String],
        isCancelled: @escaping @Sendable () -> Bool = { false },
        onItem: (@Sendable (Int, TreeMeasure) -> Void)? = nil
    ) -> [TreeMeasure] {
        guard !paths.isEmpty else { return [] }
        let walk = Walk(paths: paths, isCancelled: isCancelled, onItem: onItem)
        DispatchQueue.concurrentPerform(iterations: threadCount) { _ in walk.work() }
        return walk.results
    }
}

// MARK: - The walk

private extension TreeMeasurer {
    /// `@unchecked Sendable`: the queue is guarded by `condition`, each item by its own lock.
    final class Walk: @unchecked Sendable {
        private struct Folder {
            let item: Int
            let path: String
        }

        private let paths: [String]
        private let items: [Item]
        private let isCancelled: @Sendable () -> Bool
        private let onItem: (@Sendable (Int, TreeMeasure) -> Void)?

        private let condition = NSCondition()
        private var stack: [Folder] = []
        private var nextItem = 0
        private var openItems: Int

        init(
            paths: [String],
            isCancelled: @escaping @Sendable () -> Bool,
            onItem: (@Sendable (Int, TreeMeasure) -> Void)?
        ) {
            self.paths = paths
            self.items = paths.map { _ in Item() }
            self.isCancelled = isCancelled
            self.onItem = onItem
            self.openItems = paths.count
        }

        var results: [TreeMeasure] { items.map(\.result) }

        private enum Job {
            case start(Int)
            case folder(Folder)
        }

        func work() {
            var reader = FolderReader()
            while let job = take() {
                switch job {
                case .start(let index): begin(index, reader: &reader)
                case .folder(let folder): read(folder, reader: &reader)
                }
            }
        }

        /// Finish folders already queued before starting another item, so the queue
        /// stays short and items complete one after another.
        private func take() -> Job? {
            condition.lock()
            defer { condition.unlock() }
            while true {
                if isCancelled() {
                    condition.broadcast()
                    return nil
                }
                if let folder = stack.popLast() { return .folder(folder) }
                if nextItem < paths.count {
                    nextItem += 1
                    return .start(nextItem - 1)
                }
                if openItems == 0 {
                    condition.broadcast()
                    return nil
                }
                condition.wait(until: Date(timeIntervalSinceNow: 0.05))
            }
        }

        private func begin(_ index: Int, reader: inout FolderReader) {
            let item = items[index]
            var info = stat()
            guard lstat(paths[index], &info) == 0 else {
                finish(index)
                return
            }
            switch info.st_mode & S_IFMT {
            case S_IFDIR:
                item.device = info.st_dev
                item.addPending(1)
                read(Folder(item: index, path: paths[index]), reader: &reader)
            case S_IFREG:
                item.merge(reader.readFile(paths[index]), folders: 0)
                finish(index)
            default:
                finish(index)
            }
        }

        private func read(_ folder: Folder, reader: inout FolderReader) {
            let item = items[folder.item]
            let content = reader.readFolder(folder.path, device: item.device)
            item.addPending(content.folders.count)
            if !content.folders.isEmpty {
                condition.lock()
                for name in content.folders {
                    stack.append(Folder(item: folder.item, path: folder.path + "/" + name))
                }
                condition.broadcast()
                condition.unlock()
            }
            if item.merge(content.partial, folders: 1) { finish(folder.item) }
        }

        private func finish(_ index: Int) {
            let result = items[index].seal()
            condition.lock()
            openItems -= 1
            if openItems == 0 { condition.broadcast() }
            condition.unlock()
            onItem?(index, result)
        }
    }

    /// Running totals for one item. Files that share storage wait here until the whole
    /// item is read, because only then is it known whether every sharer is inside.
    final class Item: @unchecked Sendable {
        var device: dev_t = 0
        private let lock = NSLock()
        private var pending = 0
        private var total = TreeMeasure()
        private var hardLinks: [UInt64: (seen: UInt32, links: UInt32, size: Int64)] = [:]
        private var clones: [UInt64: (seen: UInt32, clones: UInt32, largest: Int64, privateBytes: Int64)] = [:]

        var result: TreeMeasure {
            lock.lock(); defer { lock.unlock() }
            return total
        }

        func addPending(_ count: Int) {
            lock.lock(); defer { lock.unlock() }
            pending += count
        }

        /// Returns true when this was the item's last folder.
        @discardableResult
        func merge(_ partial: Partial, folders: Int) -> Bool {
            lock.lock(); defer { lock.unlock() }
            total.allocatedBytes += partial.allocated
            total.reclaimableBytes += partial.reclaimable
            total.fileCount += partial.files
            total.deniedCount += partial.denied
            if partial.newest > 0 {
                let date = Date(timeIntervalSince1970: partial.newest)
                if total.newestModification.map({ date > $0 }) ?? true { total.newestModification = date }
            }
            for link in partial.hardLinks {
                hardLinks[link.id, default: (0, link.count, link.size)].seen += 1
            }
            for clone in partial.clones {
                var known = clones[clone.id] ?? (0, clone.count, 0, 0)
                known.seen += 1
                known.largest = max(known.largest, clone.size)
                known.privateBytes += clone.privateBytes
                clones[clone.id] = known
            }
            pending -= folders
            return pending == 0
        }

        func seal() -> TreeMeasure {
            lock.lock(); defer { lock.unlock() }
            for link in hardLinks.values {
                total.allocatedBytes += link.size
                if link.seen >= link.links { total.reclaimableBytes += link.size }
            }
            for clone in clones.values {
                // Every copy is inside: the shared blocks go too. Otherwise only the
                // blocks no other copy points to come back.
                let allInside = clone.clones > 0 && clone.seen >= clone.clones
                total.reclaimableBytes += allInside ? max(clone.largest, clone.privateBytes) : clone.privateBytes
            }
            hardLinks = [:]
            clones = [:]
            return total
        }
    }

    struct Partial {
        var allocated: Int64 = 0
        var reclaimable: Int64 = 0
        var files = 0
        var denied = 0
        var newest: TimeInterval = 0
        var hardLinks: [(id: UInt64, count: UInt32, size: Int64)] = []
        var clones: [(id: UInt64, count: UInt32, size: Int64, privateBytes: Int64)] = []

        mutating func add(_ entry: Entry) {
            files += 1
            newest = max(newest, entry.modified)
            if entry.links > 1 {
                hardLinks.append((entry.fileID, entry.links, entry.allocated))
            } else if entry.sharesBlocks {
                allocated += entry.allocated
                clones.append((entry.cloneID, entry.cloneCount, entry.allocated, entry.privateBytes))
            } else {
                allocated += entry.allocated
                reclaimable += entry.allocated
            }
        }
    }

    struct Entry {
        var type: UInt32 = 0
        var device: dev_t = 0
        var fileID: UInt64 = 0
        var modified: TimeInterval = 0
        var links: UInt32 = 1
        var allocated: Int64 = 0
        var privateBytes: Int64 = 0
        var cloneID: UInt64 = 0
        var cloneCount: UInt32 = 0
        var sharesBlocks = false
    }

    struct Content {
        var partial = Partial()
        var folders: [String] = []
    }
}

// MARK: - Listing one folder

/// One entry of a folder, read together with all the others.
struct FolderEntry {
    enum Kind { case file, folder, other }
    let name: String
    let kind: Kind
    let modified: Date
}

extension TreeMeasurer {
    /// The entries of one folder with their dates, without a system call per file. Nil
    /// when the folder cannot be read.
    static func list(_ path: String) -> [FolderEntry]? {
        var reader = FolderReader()
        return reader.list(path)
    }
}

// MARK: - Reading attributes

private extension TreeMeasurer {
    struct FolderReader {
        private static let bufferSize = 128 * 1024
        private var buffer = [UInt64](repeating: 0, count: bufferSize / 8)

        private static let typeRegular: UInt32 = 1    // VREG
        private static let typeDirectory: UInt32 = 2  // VDIR
        private static let mayShareBlocks: UInt64 = 0x1 // EF_MAY_SHARE_BLOCKS

        /// A kernel that does not know an attribute rejects the whole request, so ask
        /// once which set this macOS accepts and drop the newer ones until it does.
        private static let extendedAttributes: attrgroup_t = {
            let size = attrgroup_t(bitPattern: ATTR_CMNEXT_PRIVATESIZE)
            let clone = attrgroup_t(bitPattern: ATTR_CMNEXT_CLONEID)
            let flags = attrgroup_t(bitPattern: ATTR_CMNEXT_EXT_FLAGS)
            let count = attrgroup_t(bitPattern: ATTR_CMNEXT_CLONE_REFCNT)
            var scratch = [UInt64](repeating: 0, count: 512)
            for candidate in [size | clone | flags | count, size | clone | flags, 0] {
                var list = request(bulk: false, extended: candidate)
                let status = scratch.withUnsafeMutableBytes { raw in
                    getattrlist(NSTemporaryDirectory(), &list, raw.baseAddress!, raw.count, UInt32(options))
                }
                if status == 0 { return candidate }
            }
            return 0
        }()

        private static func request(bulk: Bool) -> attrlist {
            request(bulk: bulk, extended: extendedAttributes)
        }

        private static func request(bulk: Bool, extended: attrgroup_t) -> attrlist {
            var list = attrlist()
            list.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
            list.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS)
                | attrgroup_t(bitPattern: ATTR_CMN_NAME)
                | attrgroup_t(bitPattern: ATTR_CMN_DEVID)
                | attrgroup_t(bitPattern: ATTR_CMN_OBJTYPE)
                | attrgroup_t(bitPattern: ATTR_CMN_MODTIME)
                | attrgroup_t(bitPattern: ATTR_CMN_FILEID)
                | (bulk ? attrgroup_t(bitPattern: ATTR_CMN_ERROR) : 0)
            list.fileattr = attrgroup_t(bitPattern: ATTR_FILE_LINKCOUNT)
                | attrgroup_t(bitPattern: ATTR_FILE_ALLOCSIZE)
            list.forkattr = extended
            return list
        }

        private static let options = UInt64(FSOPT_ATTR_CMN_EXTENDED | FSOPT_NOFOLLOW)

        mutating func readFolder(_ path: String, device: dev_t) -> Content {
            var content = Content()
            let readable = forEachEntry(in: path) { entry, name in
                if entry.type == Self.typeDirectory {
                    // A different device number means another volume is mounted here.
                    if entry.device == device { content.folders.append(name) }
                } else if entry.type == Self.typeRegular {
                    content.partial.add(entry)
                }
            }
            if !readable, errno == EPERM || errno == EACCES { content.partial.denied += 1 }
            return content
        }

        mutating func list(_ path: String) -> [FolderEntry]? {
            var entries: [FolderEntry] = []
            let readable = forEachEntry(in: path) { entry, name in
                let kind: FolderEntry.Kind = entry.type == Self.typeDirectory ? .folder
                    : entry.type == Self.typeRegular ? .file : .other
                entries.append(FolderEntry(
                    name: name, kind: kind, modified: Date(timeIntervalSince1970: entry.modified)))
            }
            return readable ? entries : nil
        }

        /// False when the folder, or the rest of it, could not be read; `errno` says why.
        private mutating func forEachEntry(in path: String, _ body: (Entry, String) -> Void) -> Bool {
            let descriptor = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard descriptor >= 0 else { return false }
            defer {
                let reason = errno
                close(descriptor)
                errno = reason
            }
            var request = Self.request(bulk: true)
            while true {
                let count = buffer.withUnsafeMutableBytes { raw in
                    getattrlistbulk(descriptor, &request, raw.baseAddress!, raw.count, Self.options)
                }
                guard count > 0 else { return count == 0 }
                buffer.withUnsafeBytes { raw in
                    var record = raw.baseAddress!
                    for _ in 0..<count {
                        let length = Int(record.loadUnaligned(as: UInt32.self))
                        if case (let entry?, let name?) = Self.parse(record) { body(entry, name) }
                        record += length
                    }
                }
            }
        }

        mutating func readFile(_ path: String) -> Partial {
            var partial = Partial()
            var request = Self.request(bulk: false)
            let status = buffer.withUnsafeMutableBytes { raw in
                getattrlist(path, &request, raw.baseAddress!, raw.count, UInt32(Self.options))
            }
            guard status == 0 else { return partial }
            buffer.withUnsafeBytes { raw in
                if let entry = Self.parse(raw.baseAddress!).0 { partial.add(entry) }
            }
            return partial
        }

        /// One record: its length, the set of attributes that follow, then those
        /// attributes in the order of their bits, packed to four bytes.
        private static func parse(_ record: UnsafeRawPointer) -> (Entry?, String?) {
            var cursor = record + MemoryLayout<UInt32>.size
            func take<T>(_ type: T.Type) -> T {
                defer { cursor += MemoryLayout<T>.size }
                return cursor.loadUnaligned(as: type)
            }
            func has(_ set: attrgroup_t, _ bit: Int32) -> Bool { set & attrgroup_t(bitPattern: bit) != 0 }

            let returned = take(attribute_set_t.self)
            if has(returned.commonattr, ATTR_CMN_ERROR) {
                if take(UInt32.self) != 0 { return (nil, nil) }
            }
            var entry = Entry()
            var name: String?
            if has(returned.commonattr, ATTR_CMN_NAME) {
                let start = cursor
                let reference = take(attrreference_t.self)
                name = String(cString: (start + Int(reference.attr_dataoffset)).assumingMemoryBound(to: CChar.self))
            }
            if has(returned.commonattr, ATTR_CMN_DEVID) { entry.device = take(dev_t.self) }
            if has(returned.commonattr, ATTR_CMN_OBJTYPE) { entry.type = take(UInt32.self) }
            if has(returned.commonattr, ATTR_CMN_MODTIME) {
                let time = take(timespec.self)
                entry.modified = TimeInterval(time.tv_sec) + TimeInterval(time.tv_nsec) / 1e9
            }
            if has(returned.commonattr, ATTR_CMN_FILEID) { entry.fileID = take(UInt64.self) }
            if has(returned.fileattr, ATTR_FILE_LINKCOUNT) { entry.links = take(UInt32.self) }
            if has(returned.fileattr, ATTR_FILE_ALLOCSIZE) { entry.allocated = take(Int64.self) }
            var hasPrivateSize = false
            if has(returned.forkattr, ATTR_CMNEXT_PRIVATESIZE) {
                entry.privateBytes = take(Int64.self)
                hasPrivateSize = true
            }
            if has(returned.forkattr, ATTR_CMNEXT_CLONEID) { entry.cloneID = take(UInt64.self) }
            if has(returned.forkattr, ATTR_CMNEXT_EXT_FLAGS) {
                entry.sharesBlocks = take(UInt64.self) & mayShareBlocks != 0 && hasPrivateSize
            }
            if has(returned.forkattr, ATTR_CMNEXT_CLONE_REFCNT) { entry.cloneCount = take(UInt32.self) }
            return (entry, name)
        }
    }
}
