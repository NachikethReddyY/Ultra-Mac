import Foundation

// Shared contract for folder-batch optimising. Value types plus one protocol.

/// What kind of file a batch sees. Decides which optimiser handles it.
public enum FileCategory: String, Codable, CaseIterable, Sendable, Hashable, Identifiable {
    case image, pdf, video, audio, archive, officeDocument, svg, json, other

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .image: "Images"
        case .pdf: "PDFs"
        case .video: "Videos"
        case .audio: "Audio"
        case .archive: "ZIP Archives"
        case .officeDocument: "Office Documents"
        case .svg: "SVG Files"
        case .json: "JSON Files"
        case .other: "Other Files"
        }
    }

    /// Maps an extension (any case, with or without a dot) to a category.
    public init(pathExtension raw: String) {
        let ext = raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        switch ext {
        case "png", "jpg", "jpeg", "jpe", "heic", "heif", "tif", "tiff", "gif", "webp", "bmp", "avif": self = .image
        case "pdf": self = .pdf
        case "mov", "mp4", "m4v": self = .video
        case "wav", "wave", "aif", "aiff", "mp3", "m4a", "aac", "flac", "caf": self = .audio
        case "zip": self = .archive
        case "docx", "xlsx", "pptx", "odt", "ods", "odp", "epub": self = .officeDocument
        case "svg": self = .svg
        case "json": self = .json
        default: self = .other
        }
    }
}

public enum BackupMode: String, Codable, CaseIterable, Sendable, Hashable {
    /// Originals are copied to the backup folder before they are replaced. Default.
    case backupFolder
    /// No copy is kept.
    case none
}

public struct BatchOptions: Codable, Hashable, Sendable {
    public var categories: Set<FileCategory>
    public var quality: Quality
    public var stripImageMetadata: Bool
    /// Lets WAV/AIFF become Apple Lossless `.m4a`. Off by default: every other result keeps its format and name.
    public var allowFormatChange: Bool
    public var backup: BackupMode
    /// Keeps the original creation and modification dates on the result.
    public var preserveDates: Bool
    public var minimumSavingsPercent: Double
    public var minimumSavingsBytes: Int64
    public var maxFileBytes: Int64?
    public var includeHidden: Bool
    public var skipAlreadyOptimised: Bool

    public init(
        categories: Set<FileCategory> = BatchOptions.defaultCategories,
        quality: Quality = .nearLossless,
        stripImageMetadata: Bool = false,
        allowFormatChange: Bool = false,
        backup: BackupMode = .backupFolder,
        preserveDates: Bool = true,
        minimumSavingsPercent: Double = 2,
        minimumSavingsBytes: Int64 = 1024,
        maxFileBytes: Int64? = 4 * 1024 * 1024 * 1024,
        includeHidden: Bool = false,
        skipAlreadyOptimised: Bool = true
    ) {
        self.categories = categories
        self.quality = quality
        self.stripImageMetadata = stripImageMetadata
        self.allowFormatChange = allowFormatChange
        self.backup = backup
        self.preserveDates = preserveDates
        self.minimumSavingsPercent = minimumSavingsPercent
        self.minimumSavingsBytes = minimumSavingsBytes
        self.maxFileBytes = maxFileBytes
        self.includeHidden = includeHidden
        self.skipAlreadyOptimised = skipAlreadyOptimised
    }

    /// Audio, SVG and JSON are opt-in.
    public static let defaultCategories: Set<FileCategory> = [.image, .pdf, .video, .archive, .officeDocument]
    public static let standard = BatchOptions()

    /// True only when `after` is smaller than `before` by at least both minimums.
    public func isWorthReplacing(before: Int64, after: Int64) -> Bool {
        guard before > 0, after > 0, after < before else { return false }
        let saved = before - after
        return saved >= minimumSavingsBytes && Double(saved) / Double(before) * 100 >= minimumSavingsPercent
    }
}

/// One file found by a batch scan.
public struct BatchFile: Hashable, Sendable, Identifiable {
    public var id: String { url.path }
    public let url: URL
    /// Path relative to the chosen folder, e.g. `sub/report.pdf`.
    public let relativePath: String
    public let category: FileCategory
    public let bytes: Int64
    public let modified: Date

    public init(url: URL, relativePath: String, category: FileCategory, bytes: Int64, modified: Date) {
        self.url = url
        self.relativePath = relativePath
        self.category = category
        self.bytes = bytes
        self.modified = modified
    }
}

public enum BatchSkipReason: String, Codable, CaseIterable, Sendable, Hashable {
    case unsupported, categoryOff, tooLarge, alreadyOptimised, cloudPlaceholder, symlink, hardLinked, locked,
         hidden, encrypted, signed, animated, alreadyEfficient, editingFormat, needsFormatChange, notSmaller,
         changedDuringRun, noPermission, cancelled

    public var message: String {
        switch self {
        case .unsupported: "not a type the optimiser handles"
        case .categoryOff: "type switched off for this run"
        case .tooLarge: "larger than the size limit"
        case .alreadyOptimised: "already optimised"
        case .cloudPlaceholder: "not downloaded from iCloud"
        case .symlink: "a link to another file"
        case .hardLinked: "shares its data with another name (hard link)"
        case .locked: "locked in Finder"
        case .hidden: "hidden file"
        case .encrypted: "protected with a password"
        case .signed: "digitally signed"
        case .animated: "animated image"
        case .alreadyEfficient: "already in an efficient format"
        case .editingFormat: "an editing format, kept as is"
        case .needsFormatChange: "only smaller in another format, which is off"
        case .notSmaller: "would not get smaller"
        case .changedDuringRun: "changed while it was being optimised"
        case .noPermission: "Ultra Mac cannot write to it"
        case .cancelled: "cancelled"
        }
    }
}

public enum BatchOutcome: Codable, Hashable, Sendable {
    case replaced(bytesAfter: Int64)
    /// Dry run: what the file would become. Nothing changed.
    case estimated(bytesAfter: Int64)
    case skipped(BatchSkipReason)
    case failed(String)
}

public struct BatchItemResult: Identifiable, Hashable, Sendable, Codable {
    public var id: String { path }
    /// Final path (a format change gives a new name).
    public let path: String
    public let relativePath: String
    public let category: FileCategory
    public let bytesBefore: Int64
    public let outcome: BatchOutcome
    /// `FileOptimiser.id`, or `"none"`.
    public let optimiserID: String
    public let backupPath: String?
    public let durationSeconds: Double

    public init(path: String, relativePath: String, category: FileCategory, bytesBefore: Int64,
                outcome: BatchOutcome, optimiserID: String = "none", backupPath: String? = nil,
                durationSeconds: Double = 0) {
        self.path = path
        self.relativePath = relativePath
        self.category = category
        self.bytesBefore = bytesBefore
        self.outcome = outcome
        self.optimiserID = optimiserID
        self.backupPath = backupPath
        self.durationSeconds = durationSeconds
    }

    public var bytesAfter: Int64? {
        switch outcome {
        case .replaced(let after), .estimated(let after): after
        case .skipped, .failed: nil
        }
    }

    public var bytesSaved: Int64 { bytesAfter.map { max(0, bytesBefore - $0) } ?? 0 }
}

public struct BatchSummary: Hashable, Sendable {
    public var files = 0
    public var changed = 0
    public var estimated = 0
    public var skipped = 0
    public var failed = 0
    /// Bytes before, of changed and estimated files only.
    public var bytesBefore: Int64 = 0
    public var bytesSaved: Int64 = 0
    public var savedByCategory: [FileCategory: Int64] = [:]
    public var skippedByReason: [BatchSkipReason: Int] = [:]

    public init() {}

    public static func from(_ results: [BatchItemResult]) -> BatchSummary {
        var summary = BatchSummary()
        for result in results {
            summary.files += 1
            switch result.outcome {
            case .replaced: summary.changed += 1
            case .estimated: summary.estimated += 1
            case .skipped(let reason):
                summary.skipped += 1
                summary.skippedByReason[reason, default: 0] += 1
            case .failed: summary.failed += 1
            }
            if result.bytesAfter != nil {
                summary.bytesBefore += result.bytesBefore
                summary.bytesSaved += result.bytesSaved
                summary.savedByCategory[result.category, default: 0] += result.bytesSaved
            }
        }
        return summary
    }
}

public struct BatchProgress: Hashable, Sendable {
    public var total: Int
    public var done: Int
    public var currentPath: String?
    public var bytesSaved: Int64

    public init(total: Int, done: Int = 0, currentPath: String? = nil, bytesSaved: Int64 = 0) {
        self.total = total
        self.done = done
        self.currentPath = currentPath
        self.bytesSaved = bytesSaved
    }
}

/// Thrown by an optimiser to leave a file alone. Not an error.
public struct BatchSkip: Error, Equatable, Sendable {
    public let reason: BatchSkipReason
    public init(_ reason: BatchSkipReason) { self.reason = reason }
}

/// One kind of file optimisation. Implementations never modify `input`.
public protocol FileOptimiser: Sendable {
    /// Stable id for results and the ledger, e.g. `batch-pdf`.
    var id: String { get }
    var categories: Set<FileCategory> { get }
    /// False when a needed tool or OS feature is missing.
    var isAvailable: Bool { get }
    /// Writes an optimised copy of `input` to `output`, which does not exist yet and
    /// has the extension `outputExtension(for:options:)` returns. Throws `BatchSkip`
    /// to leave the file alone, any other error for a failure.
    func optimise(input: URL, output: URL, options: BatchOptions) async throws
    /// Extension the result will have. Default: the input's.
    func outputExtension(for input: URL, options: BatchOptions) -> String
    /// Estimated size after optimising, without changing anything.
    /// Default: runs `optimise` into a temp folder and measures it.
    func estimate(input: URL, options: BatchOptions) async throws -> Int64
}

public extension FileOptimiser {
    func outputExtension(for input: URL, options: BatchOptions) -> String { input.pathExtension }

    func estimate(input: URL, options: BatchOptions) async throws -> Int64 {
        try await BatchEstimate.byRunning(self, input: input, options: options)
    }
}

public enum BatchEstimate {
    /// Runs `optimiser` into a throwaway temp folder and returns the result's size.
    public static func byRunning(_ optimiser: some FileOptimiser, input: URL, options: BatchOptions) async throws -> Int64 {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("ultramac-estimate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let ext = optimiser.outputExtension(for: input, options: options)
        let output = scratch.appendingPathComponent(ext.isEmpty ? "estimate" : "estimate.\(ext)")
        try await optimiser.optimise(input: input, output: output, options: options)
        let size = try FileManager.default.attributesOfItem(atPath: output.path)[.size] as? NSNumber
        return size?.int64Value ?? 0
    }
}
