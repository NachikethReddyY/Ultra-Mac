import CryptoKit
import Darwin
import Foundation

/// Files with the same bytes. Nothing in a group is ever selected here.
public struct DuplicateGroup: Identifiable, Hashable, Sendable {
    /// Full SHA-256 hex of the contents.
    public let id: String
    /// Logical size of one copy.
    public let fileBytes: Int64
    /// Oldest first.
    public var items: [CleanableItem]
    /// Items that share storage with another item in the group (APFS clones).
    public var clonedItemIDs: Set<UUID>
    /// Bytes freed by keeping one copy.
    public var reclaimableBytes: Int64
}

/// Finds duplicate files by size, then partial hash, then full hash. Read-only.
public struct DuplicateFinder: Sendable {
    private let minBytes: Int64
    private let chunk: Int

    public init(minBytes: Int64 = 100 * 1024, chunk: Int = 64 * 1024) {
        self.minBytes = minBytes
        self.chunk = chunk
    }

    public func find(in roots: [URL], excluded: [URL] = [], sizer: DirectorySizer,
                     progress: @escaping @Sendable (String) -> Void = { _ in }) async throws -> [DuplicateGroup] {
        try Task.checkCancellation()
        let candidates = try CandidateWalk.files(in: roots, excluded: excluded, minBytes: minBytes)
        let sameSizeGroups = Dictionary(grouping: candidates, by: \.size).values.filter { $0.count > 1 }
        let total = sameSizeGroups.reduce(0) { $0 + $1.count }
        var hashed = 0
        var groups: [DuplicateGroup] = []
        for sameSize in sameSizeGroups {
            var byPartial: [String: [FileCandidate]] = [:]
            for file in sameSize {
                try Task.checkCancellation()
                hashed += 1
                progress("Hashing \(hashed) of \(total) files")
                if let hash = try? Self.partialHash(file.url, chunk: chunk) {
                    byPartial[hash, default: []].append(file)
                }
            }
            for partial in byPartial.values where partial.count > 1 {
                var byFull: [String: [FileCandidate]] = [:]
                for file in partial {
                    try Task.checkCancellation()
                    if let hash = try? Self.fullHash(file.url) {
                        byFull[hash, default: []].append(file)
                    }
                }
                for (hash, same) in byFull where same.count > 1 {
                    let items = try await CandidateWalk.groupItems(same, groupID: hash, kind: .duplicate, sizer: sizer)
                    guard !items.isEmpty else { continue }
                    let clones = Self.cloneFacts(items)
                    groups.append(DuplicateGroup(id: hash, fileBytes: same[0].size, items: items,
                                                 clonedItemIDs: clones.cloned, reclaimableBytes: clones.reclaimable))
                }
            }
        }
        return groups.sorted { $0.reclaimableBytes > $1.reclaimableBytes }
    }

    /// SHA-256 of the first and last `chunk` bytes (whole file when smaller than 2 × chunk).
    static func partialHash(_ url: URL, chunk: Int) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        var hasher = SHA256()
        if size < UInt64(chunk * 2) {
            try handle.seek(toOffset: 0)
            hasher.update(data: try handle.readToEnd() ?? Data())
        } else {
            try handle.seek(toOffset: 0)
            hasher.update(data: try handle.read(upToCount: chunk) ?? Data())
            try handle.seek(toOffset: size - UInt64(chunk))
            hasher.update(data: try handle.read(upToCount: chunk) ?? Data())
        }
        return CandidateWalk.hex(hasher.finalize())
    }

    /// SHA-256 of the whole file, streamed in 1 MB reads.
    static func fullHash(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let data = try handle.read(upToCount: 1 << 20), !data.isEmpty {
            hasher.update(data: data)
        }
        return CandidateWalk.hex(hasher.finalize())
    }

    /// Clone-shared items, and the bytes freed by keeping the first item. Each distinct
    /// clone id among the removed items counts once.
    private static func cloneFacts(_ items: [CleanableItem]) -> (cloned: Set<UUID>, reclaimable: Int64) {
        let infos = items.map { CloneInfo.read($0.url) }
        var sharing: [UInt64: Int] = [:]
        for case let info? in infos where info.mayShareBlocks {
            sharing[info.cloneID, default: 0] += 1
        }
        var cloned = Set<UUID>()
        for (item, info) in zip(items, infos) {
            if let info, info.mayShareBlocks, sharing[info.cloneID, default: 0] > 1 {
                cloned.insert(item.id)
            }
        }
        // The kept (first) item's clone id is already "counted": clones sharing blocks with it free nothing.
        var countedClones = Set<UInt64>()
        if let kept = infos.first ?? nil, kept.mayShareBlocks {
            countedClones.insert(kept.cloneID)
        }
        var reclaimable: Int64 = 0
        for (item, info) in zip(items, infos).dropFirst() {
            if let info, info.mayShareBlocks {
                guard countedClones.insert(info.cloneID).inserted else { continue }
            }
            reclaimable += item.allocatedBytes
        }
        return (cloned, reclaimable)
    }
}

/// A regular file found by `CandidateWalk`, with its `lstat` snapshot.
struct FileCandidate: Sendable {
    let url: URL
    let snapshot: ItemSnapshot

    var size: Int64 { snapshot.size }
}

enum GroupKind: Sendable {
    case duplicate, similar

    func source(_ id: String, copies: Int) -> CleanableSource {
        switch self {
        case .duplicate: .duplicate(groupID: id, copies: copies)
        case .similar: .similarImage(groupID: id, copies: copies)
        }
    }

    func note(others: Int) -> String {
        switch self {
        case .duplicate: "Same contents as \(others) other files"
        case .similar: "Looks like \(others) other images"
        }
    }
}

/// Shared walk and grouping for the duplicate and similar-image finders.
enum CandidateWalk {
    private static let sfDataless: UInt32 = 0x40000000

    /// Regular files under `roots` at least `minBytes` long. Skips hidden files, package
    /// contents, symlinks, dataless (iCloud placeholder) files, anything under `excluded`,
    /// and later hard links to a file already seen (the first path is kept).
    static func files(in roots: [URL], excluded: [URL], minBytes: Int64,
                      accept: (URL) -> Bool = { _ in true }) throws -> [FileCandidate] {
        let skipped = excluded.map { CleanerPath.realPath($0.path).map { URL(fileURLWithPath: $0) } ?? $0 }
        var seen = Set<String>()
        var result: [FileCandidate] = []
        var visited = 0
        for root in roots {
            guard let real = CleanerPath.realPath(root.path),
                  let walker = FileManager.default.enumerator(
                      at: URL(fileURLWithPath: real, isDirectory: true),
                      includingPropertiesForKeys: [.isPackageKey],
                      options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in walker {
                visited += 1
                if visited % 500 == 0 { try Task.checkCancellation() }
                if skipped.contains(where: { CleanerPath.isSameOrInside(url, $0) }) {
                    walker.skipDescendants()
                    continue
                }
                var info = stat()
                guard lstat(url.path, &info) == 0 else { continue }
                let type = info.st_mode & S_IFMT
                if type == S_IFDIR {
                    if (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true {
                        walker.skipDescendants()
                    }
                    continue
                }
                guard type == S_IFREG, info.st_size >= minBytes, info.st_flags & sfDataless == 0 else { continue }
                guard accept(url), seen.insert("\(info.st_dev)-\(info.st_ino)").inserted,
                      let snapshot = ItemSnapshot.capture(url) else { continue }
                result.append(FileCandidate(url: url, snapshot: snapshot))
            }
        }
        return result
    }

    /// Builds the items of one group, oldest first. Returns nothing unless two or more survive.
    static func groupItems(_ files: [FileCandidate], groupID: String, kind: GroupKind,
                           sizer: DirectorySizer) async throws -> [CleanableItem] {
        var made: [CleanableItem] = []
        for file in files.sorted(by: { $0.snapshot.modified < $1.snapshot.modified }) {
            try Task.checkCancellation()
            if let item = await CleanableItem.make(url: file.url, source: kind.source(groupID, copies: files.count),
                                                   risk: .caution, sizer: sizer,
                                                   note: kind.note(others: files.count - 1)) {
                made.append(item)
            }
        }
        guard made.count > 1 else { return [] }
        return made.map { item in
            item.retagged(source: kind.source(groupID, copies: made.count), note: kind.note(others: made.count - 1))
        }
    }

    static func digest(_ text: String) -> String {
        hex(SHA256.hash(data: Data(text.utf8)))
    }

    static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}

extension CleanableItem {
    /// The same item with a new source and note (the group size is known only after sizing).
    func retagged(source: CleanableSource, note: String) -> CleanableItem {
        CleanableItem(id: id, url: url, name: name, source: source, risk: risk, allocatedBytes: allocatedBytes,
                      snapshot: snapshot, ownerBundleID: ownerBundleID, note: note, lastUsed: lastUsed)
    }
}
