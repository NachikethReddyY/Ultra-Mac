import Darwin
import Foundation

public struct SizeTotals: Hashable, Sendable {
    public var allocated: Int64 = 0     // st_blocks * 512, hard links once
    public var logical: Int64 = 0       // st_size
    public var files: Int = 0
    public var dataless: Int = 0        // iCloud placeholders (st_flags & 0x40000000, SF_DATALESS)
    public var unreadable: Int = 0      // folders the enumerator could not open
    public init() {}
}

/// Sizes files and folders on disk. Never follows symlinks; hard links are counted once
/// for the lifetime of the sizer (until `forgetSeenLinks()`).
public actor DirectorySizer {
    private let sfDataless: UInt32 = 0x40000000
    private var seenLinks: Set<String> = []

    public init() {}

    /// Recursive size of a file or folder. Never follows symlinks (a link counts its own blocks).
    /// Files with st_nlink > 1 are counted once per (st_dev, st_ino) across every call on this
    /// sizer, until `forgetSeenLinks()`. Checks `Task.isCancelled` every 500 entries and returns
    /// the partial total when cancelled.
    public func size(of url: URL) -> SizeTotals {
        var totals = SizeTotals()
        var root = stat()
        guard lstat(url.path, &root) == 0 else { return totals }
        guard (root.st_mode & S_IFMT) == S_IFDIR else {
            addEntry(root, to: &totals)
            return totals
        }
        let unreadable = Counter()
        let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [],
            options: [],
            errorHandler: { _, _ in
                unreadable.count += 1
                return true
            }
        )
        var visited = 0
        while let entry = enumerator?.nextObject() as? URL {
            visited += 1
            if visited % 500 == 0, Task.isCancelled { break }
            var info = stat()
            guard lstat(entry.path, &info) == 0 else { continue }
            if (info.st_mode & S_IFMT) == S_IFDIR { continue }
            addEntry(info, to: &totals)
        }
        totals.unreadable = unreadable.count
        return totals
    }

    public func forgetSeenLinks() {
        seenLinks.removeAll()
    }

    private func addEntry(_ info: stat, to totals: inout SizeTotals) {
        let type = info.st_mode & S_IFMT
        if type == S_IFREG, info.st_nlink > 1 {
            let key = "\(info.st_dev):\(info.st_ino)"
            guard seenLinks.insert(key).inserted else { return }
        }
        totals.allocated += Int64(info.st_blocks) * 512
        totals.logical += Int64(info.st_size)
        totals.files += 1
        if info.st_flags & sfDataless != 0 { totals.dataless += 1 }
    }
}

/// Counts enumerator errors from the synchronous error handler.
private final class Counter {
    var count = 0
}
