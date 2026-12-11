import Darwin
import Foundation

public struct LargeOldOptions: Sendable, Hashable {
    public var roots: [URL]
    public var minLargeBytes: Int64 = 100 * 1024 * 1024
    public var oldAfterDays: Int = 365
    public var minOldBytes: Int64 = 10 * 1024 * 1024
    /// e.g. ~/Library; skipped entirely.
    public var excluded: [URL] = []
    /// A large file is only offered when nobody has opened it for this long...
    public var staleAfterDays: Int = 90
    /// ...or when it is an installer or archive (a disk image, package or zip) left for this long.
    public var disposableAfterDays: Int = 3

    public init(roots: [URL], minLargeBytes: Int64 = 100 * 1024 * 1024, oldAfterDays: Int = 365,
                minOldBytes: Int64 = 10 * 1024 * 1024, excluded: [URL] = [],
                staleAfterDays: Int = 90, disposableAfterDays: Int = 3) {
        self.roots = roots
        self.minLargeBytes = minLargeBytes
        self.oldAfterDays = oldAfterDays
        self.minOldBytes = minOldBytes
        self.excluded = excluded
        self.staleAfterDays = staleAfterDays
        self.disposableAfterDays = disposableAfterDays
    }
}

/// Finds large files that are probably not needed: ones nobody has opened for a while, and
/// installers and archives that have done their job. A big file you used recently is not listed,
/// because being large alone does not make a file unnecessary.
public struct LargeOldFinder: Sendable {
    private let now: Date

    public init(now: Date = Date()) {
        self.now = now
    }

    public func find(_ options: LargeOldOptions, sizer: DirectorySizer,
                     progress: @escaping @Sendable (Int) -> Void = { _ in }) async -> [CleanableItem] {
        let hits = collect(options, progress: progress)
        var items: [CleanableItem] = []
        for hit in hits {
            if Task.isCancelled { break }
            if let item = await CleanableItem.make(url: hit.url, source: hit.source, risk: .caution, sizer: sizer,
                                                   note: hit.note, lastUsed: hit.lastUsed) {
                items.append(item)
            }
        }
        return items.sorted { $0.allocatedBytes > $1.allocatedBytes }
    }

    private struct Hit {
        let url: URL
        let source: CleanableSource
        let note: String
        let lastUsed: Date
    }

    private static let sfDataless: UInt32 = 0x40000000

    /// Files that are usually safe to remove once they have been opened or unpacked.
    private static let disposableExtensions: Set<String> = [
        "dmg", "pkg", "iso", "ipsw", "xip", "zip", "tar", "gz", "tgz", "bz2", "7z", "rar", "xcarchive",
    ]

    /// Synchronous walk: no awaits while the enumerator is alive.
    private func collect(_ options: LargeOldOptions, progress: @escaping @Sendable (Int) -> Void) -> [Hit] {
        let cutoff = now.addingTimeInterval(-Double(options.oldAfterDays) * 86_400)
        let staleCutoff = now.addingTimeInterval(-Double(options.staleAfterDays) * 86_400)
        let disposableCutoff = now.addingTimeInterval(-Double(options.disposableAfterDays) * 86_400)
        let keys: [URLResourceKey] = [.isPackageKey, .isSymbolicLinkKey]
        var hits: [Hit] = []
        var seen = 0
        for root in options.roots {
            guard let walker = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { _, _ in true }
            ) else { continue }
            for case let url as URL in walker {
                if Task.isCancelled { return hits }
                if options.excluded.contains(where: { CleanerPath.isSameOrInside(url, $0) }) {
                    walker.skipDescendants()
                    continue
                }
                let values = try? url.resourceValues(forKeys: Set(keys))
                if values?.isPackage == true || values?.isSymbolicLink == true {
                    walker.skipDescendants()
                    continue
                }
                var info = stat()
                guard lstat(url.path, &info) == 0,
                      (info.st_mode & S_IFMT) == S_IFREG,
                      info.st_flags & Self.sfDataless == 0 else { continue }
                seen += 1
                if seen % 500 == 0 { progress(seen) }

                let allocated = Int64(info.st_blocks) * 512
                let lastUsed = Date(timeIntervalSince1970: max(Self.seconds(info.st_atimespec),
                                                               Self.seconds(info.st_mtimespec)))
                let isOld = lastUsed < cutoff
                let since = "Not opened since \(lastUsed.formatted(date: .abbreviated, time: .omitted))"
                let disposable = Self.disposableExtensions.contains(url.pathExtension.lowercased())
                if allocated >= options.minLargeBytes {
                    if disposable, lastUsed < disposableCutoff {
                        let kind = url.pathExtension.lowercased() == "dmg" || url.pathExtension.lowercased() == "pkg"
                            ? "Installer" : "Archive"
                        hits.append(Hit(url: url, source: .largeFile,
                                        note: "\(kind) that has probably done its job. \(since)",
                                        lastUsed: lastUsed))
                    } else if lastUsed < staleCutoff {
                        hits.append(Hit(url: url, source: .largeFile, note: since, lastUsed: lastUsed))
                    }
                    // A large file opened recently is something you are using: not listed.
                } else if isOld, allocated >= options.minOldBytes {
                    hits.append(Hit(url: url, source: .oldFile, note: since, lastUsed: lastUsed))
                }
            }
        }
        progress(seen)
        return hits
    }

    private static func seconds(_ spec: timespec) -> TimeInterval {
        TimeInterval(spec.tv_sec) + TimeInterval(spec.tv_nsec) / 1_000_000_000
    }
}
