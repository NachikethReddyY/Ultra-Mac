import Darwin
import Foundation

/// One folder or file in a space map. Aggregates stand in for the smaller items that were dropped.
public struct SpaceNode: Identifiable, Hashable, Sendable {
    public let id: String             // path; aggregates use "<parent path>/…"
    public let name: String
    public let url: URL
    public var allocated: Int64
    public let isDirectory: Bool
    public let isPackage: Bool
    public var isRestricted: Bool     // could not be listed (Full Disk Access)
    public let isAggregate: Bool      // "N smaller items"
    public var aggregateCount: Int
    public var children: [SpaceNode]  // largest first
}

/// Builds a size tree of a folder. Reads metadata only; never follows symlinks, never leaves the volume.
public struct SpaceScanner: Sendable {
    private let keepChildren: Int

    public init(keepChildren: Int = 40) {
        self.keepChildren = max(0, keepChildren)
    }

    /// Builds the tree under `root`. Hard links counted once; symlinks counted as links;
    /// other volumes (different st_dev) not entered; packages sized but their children dropped.
    /// Throws CancellationError when cancelled. `progress` gets bytes counted so far, at most 10 times a second.
    public func scan(_ root: URL, progress: @escaping @Sendable (Int64) -> Void = { _ in }) async throws -> SpaceNode {
        let keep = keepChildren
        let task = Task.detached(priority: .utility) { () throws -> SpaceNode in
            var stats = stat()
            guard lstat(root.path, &stats) == 0 else { throw CocoaError(.fileNoSuchFile) }
            var walk = SpaceWalk(keepChildren: keep, rootDevice: stats.st_dev, progress: progress)
            guard let node = try walk.node(at: root, isRoot: true) else { throw CocoaError(.fileNoSuchFile) }
            progress(walk.counted)
            return node
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }
}

/// The synchronous walk behind `SpaceScanner.scan`. Runs on a detached task.
private struct SpaceWalk {
    private struct LinkKey: Hashable {
        let device: dev_t
        let inode: ino_t
    }

    let keepChildren: Int
    let rootDevice: dev_t
    let progress: @Sendable (Int64) -> Void
    var counted: Int64 = 0
    private var seenLinks = Set<LinkKey>()
    private var lastReport = Date.distantPast

    init(keepChildren: Int, rootDevice: dev_t, progress: @escaping @Sendable (Int64) -> Void) {
        self.keepChildren = keepChildren
        self.rootDevice = rootDevice
        self.progress = progress
    }

    /// nil for entries that are skipped (unreadable metadata, another volume).
    mutating func node(at url: URL, isRoot: Bool) throws -> SpaceNode? {
        try Task.checkCancellation()
        var stats = stat()
        guard lstat(url.path, &stats) == 0 else { return nil }
        if !isRoot && stats.st_dev != rootDevice { return nil }

        let type = stats.st_mode & mode_t(S_IFMT)
        if type == mode_t(S_IFDIR) {
            return try directoryNode(url)
        }
        var size = Int64(stats.st_blocks) * 512
        // Symlinks are counted as links. Regular files with several names are counted once.
        if type != mode_t(S_IFLNK) && stats.st_nlink > 1 {
            if !seenLinks.insert(LinkKey(device: stats.st_dev, inode: stats.st_ino)).inserted {
                size = 0
            }
        }
        record(size)
        return SpaceNode(
            id: url.path, name: url.lastPathComponent, url: url, allocated: size,
            isDirectory: false, isPackage: false, isRestricted: false,
            isAggregate: false, aggregateCount: 0, children: []
        )
    }

    private mutating func directoryNode(_ url: URL) throws -> SpaceNode {
        let isPackage = (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage ?? false
        var entries: [URL] = []
        var restricted = false
        do {
            entries = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [])
        } catch {
            restricted = true
        }

        var children: [SpaceNode] = []
        var total: Int64 = 0
        for entry in entries {
            guard let child = try node(at: entry, isRoot: false) else { continue }
            total += child.allocated
            children.append(child)
        }

        if isPackage {
            children = []
        } else {
            children = collapse(children, parent: url)
        }
        return SpaceNode(
            id: url.path, name: url.lastPathComponent, url: url, allocated: total,
            isDirectory: true, isPackage: isPackage, isRestricted: restricted,
            isAggregate: false, aggregateCount: 0, children: children
        )
    }

    /// Keeps the largest `keepChildren` children and folds the rest into one aggregate.
    private func collapse(_ children: [SpaceNode], parent: URL) -> [SpaceNode] {
        var sorted = Self.largestFirst(children)
        guard sorted.count > keepChildren else { return sorted }
        let dropped = Array(sorted[keepChildren...])
        sorted = Array(sorted.prefix(keepChildren))
        let aggregate = SpaceNode(
            id: parent.path + "/…", name: "\(dropped.count) smaller items", url: parent,
            allocated: dropped.reduce(0) { $0 + $1.allocated },
            isDirectory: false, isPackage: false, isRestricted: false,
            isAggregate: true, aggregateCount: dropped.count, children: []
        )
        return Self.largestFirst(sorted + [aggregate])
    }

    private static func largestFirst(_ nodes: [SpaceNode]) -> [SpaceNode] {
        nodes.sorted { lhs, rhs in
            lhs.allocated != rhs.allocated ? lhs.allocated > rhs.allocated : lhs.id < rhs.id
        }
    }

    private mutating func record(_ size: Int64) {
        counted += size
        let now = Date()
        if now.timeIntervalSince(lastReport) >= 0.1 {
            lastReport = now
            progress(counted)
        }
    }
}
