import Darwin
import Foundation

/// Lists the files a folder batch will work on, and records why every other file is left alone.
public enum BatchScanner {
    private static let immutableFlag: UInt32 = 0x2 // UF_IMMUTABLE
    private static let datalessFlag: UInt32 = 0x4000_0000 // SF_DATALESS (iCloud placeholder)

    /// Every regular file under `folder` (recursive), split into files to work on and files left alone.
    /// Throws only when `folder` is not a folder that can be listed.
    public static func scan(folder: URL, options: BatchOptions, optimisers: [any FileOptimiser])
        throws -> (files: [BatchFile], skipped: [BatchItemResult])
    {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey, .ubiquitousItemDownloadingStatusKey]
        var mask: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
        if !options.includeHidden { mask.insert(.skipsHiddenFiles) }
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys, options: mask) else {
            throw CocoaError(.fileReadNoPermission)
        }
        let available = optimisers.filter(\.isAvailable)
        var files: [BatchFile] = []
        var skipped: [BatchItemResult] = []
        for case let url as URL in enumerator {
            try Task.checkCancellation()
            let name = url.lastPathComponent
            if name.hasPrefix(".ultramac-") { continue }
            guard let info = lstatInfo(url) else { continue }
            let mode = info.st_mode & S_IFMT
            let relative = FileFactsReader.relativePath(of: url, in: folder)
            let category = FileCategory(pathExtension: url.pathExtension)
            let size = Int64(info.st_size)
            func reject(_ reason: BatchSkipReason) {
                skipped.append(BatchItemResult(path: url.path, relativePath: relative, category: category,
                                               bytesBefore: size, outcome: .skipped(reason)))
            }

            if mode == S_IFLNK { reject(.symlink); continue }
            guard mode == S_IFREG else { continue }

            let downloading = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus
            if info.st_nlink > 1 { reject(.hardLinked); continue }
            if info.st_flags & immutableFlag != 0 { reject(.locked); continue }
            if info.st_flags & datalessFlag != 0 || name.hasSuffix(".icloud") || (downloading.map { $0 != .current } ?? false) {
                reject(.cloudPlaceholder); continue
            }
            if category == .other { reject(.unsupported); continue }
            if !options.categories.contains(category) { reject(.categoryOff); continue }
            if !available.contains(where: { $0.categories.contains(category) }) { reject(.unsupported); continue }
            if let limit = options.maxFileBytes, size > limit { reject(.tooLarge); continue }
            if options.skipAlreadyOptimised, FileFactsReader.hasMarker(url) { reject(.alreadyOptimised); continue }
            let fm = FileManager.default
            if !fm.isWritableFile(atPath: url.path) || !fm.isWritableFile(atPath: url.deletingLastPathComponent().path) {
                reject(.noPermission); continue
            }
            files.append(BatchFile(url: url, relativePath: relative, category: category, bytes: size,
                                   modified: BatchFileSignature.date(of: info)))
        }
        return (files.sorted { $0.relativePath < $1.relativePath },
                skipped.sorted { $0.relativePath < $1.relativePath })
    }

    /// `lstat` without following links. Nil when the file has gone.
    static func lstatInfo(_ url: URL) -> stat? {
        var info = stat()
        return lstat(url.path, &info) == 0 ? info : nil
    }
}

/// What a file looked like at one moment. Changes when it is saved over or replaced.
public struct BatchFileSignature: Equatable, Sendable {
    public let size: Int64
    public let modified: Date
    public let inode: UInt64

    /// `lstat`; nil when the file is missing.
    public init?(url: URL) {
        guard let info = BatchScanner.lstatInfo(url) else { return nil }
        size = Int64(info.st_size)
        modified = Self.date(of: info)
        inode = UInt64(info.st_ino)
    }

    static func date(of info: stat) -> Date {
        Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1_000_000_000)
    }
}
