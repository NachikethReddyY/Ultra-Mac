import Foundation

// Shared contract for the file optimiser. Every other optimiser file builds on these types.
// Pure value types only: no I/O, no UI, so they are easy to test and to pass between threads.

/// Image kinds the optimiser understands, identified by file extension.
public enum ImageKind: String, Codable, CaseIterable, Sendable, Hashable {
    case png, jpeg, heic, tiff, gif, webp, bmp, avif
    /// Anything else. Never processed.
    case other

    /// Maps an extension (any case, with or without a dot) to a kind.
    /// `jpg` maps to `.jpeg`, `heif` to `.heic`, `tif` to `.tiff`.
    public init(pathExtension raw: String) {
        let ext = raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        switch ext {
        case "png": self = .png
        case "jpg", "jpeg", "jpe": self = .jpeg
        case "heic", "heif": self = .heic
        case "tif", "tiff": self = .tiff
        case "gif": self = .gif
        case "webp": self = .webp
        case "bmp": self = .bmp
        case "avif": self = .avif
        default: self = .other
        }
    }

    /// The extension written for a file of this kind.
    public var fileExtension: String {
        switch self {
        case .jpeg: "jpg"
        case .heic: "heic"
        case .tiff: "tiff"
        case .other: "bin"
        default: rawValue
        }
    }
}

/// Formats a `convert` step can write.
public enum OutputFormat: String, Codable, CaseIterable, Sendable, Hashable {
    case png, jpeg, heic

    public var imageKind: ImageKind {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        case .heic: .heic
        }
    }
}

/// How hard an `optimise` step works.
public enum Quality: String, Codable, CaseIterable, Sendable, Hashable {
    /// Default. No visible loss.
    case nearLossless
    /// Smaller files, visible loss is possible.
    case smaller
}

/// One thing an automation does to a file. Steps run in order.
public enum Step: Codable, Hashable, Sendable {
    case convert(OutputFormat)
    case optimise(Quality)
    /// Scales so the longest edge is at most this many pixels. Never enlarges.
    case downscale(maxLongEdge: Int)
    case stripMetadata
}

/// Conditions an automation (or a folder) uses to decide whether a file qualifies.
/// A `nil` field means "no condition on this".
public struct FilterCondition: Codable, Hashable, Sendable {
    public var kinds: Set<ImageKind>?
    public var minBytes: Int64?
    public var maxBytes: Int64?
    /// Case-insensitive substring of the file name.
    public var nameContains: String?
    public var minLongEdge: Int?

    public init(
        kinds: Set<ImageKind>? = nil,
        minBytes: Int64? = nil,
        maxBytes: Int64? = nil,
        nameContains: String? = nil,
        minLongEdge: Int? = nil
    ) {
        self.kinds = kinds
        self.minBytes = minBytes
        self.maxBytes = maxBytes
        self.nameContains = nameContains
        self.minLongEdge = minLongEdge
    }

    public static let any = FilterCondition()
}

/// Folder-level type rule.
public enum TypeMode: Codable, Hashable, Sendable {
    /// Every image kind is allowed, except those listed.
    case blacklist(Set<ImageKind>)
    /// Only the listed kinds are allowed.
    case whitelist(Set<ImageKind>)

    public static let allImages = TypeMode.blacklist([])
}

/// A named set of steps that runs on files matching `filter`.
public struct Automation: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var isEnabled: Bool
    public var filter: FilterCondition
    public var steps: [Step]

    public init(
        id: UUID = UUID(),
        name: String,
        isEnabled: Bool = true,
        filter: FilterCondition = .any,
        steps: [Step]
    ) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
        self.filter = filter
        self.steps = steps
    }
}

/// Everything the optimiser does for one watched folder.
public struct FolderRule: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    /// Stored portable (`~/…`). Resolve with the app's path helper before watching.
    public var folderPath: String
    public var isEnabled: Bool
    public var typeMode: TypeMode
    /// Gitignore-style patterns, matched against the path relative to the folder.
    public var ignorePatterns: [String]
    /// Flood guard: more new files than this in one burst are left alone and reported.
    public var maxFilesPerBurst: Int
    /// Smallest and largest file size handled. `nil` means no limit.
    public var minBytes: Int64?
    public var maxBytes: Int64?
    /// Ordered. The first enabled automation whose filter matches the file runs.
    public var automations: [Automation]
    /// When the folder was added. Catching up never touches older files. `nil` in rules saved before this existed.
    public var createdAt: Date?

    public init(
        id: UUID = UUID(),
        folderPath: String,
        isEnabled: Bool = true,
        typeMode: TypeMode = .allImages,
        ignorePatterns: [String] = [],
        maxFilesPerBurst: Int = 25,
        minBytes: Int64? = nil,
        maxBytes: Int64? = nil,
        automations: [Automation] = [],
        createdAt: Date? = Date()
    ) {
        self.id = id
        self.folderPath = folderPath
        self.isEnabled = isEnabled
        self.typeMode = typeMode
        self.ignorePatterns = ignorePatterns
        self.maxFilesPerBurst = maxFilesPerBurst
        self.minBytes = minBytes
        self.maxBytes = maxBytes
        self.automations = automations
        self.createdAt = createdAt
    }
}

/// Facts about one file, gathered by the watcher. The matcher works only from these.
public struct FileFacts: Equatable, Sendable {
    /// File name with extension, e.g. `Screenshot 2026-11-30.png`.
    public var name: String
    /// Path relative to the watched folder, e.g. `sub/shot.png`.
    public var relativePath: String
    public var kind: ImageKind
    public var bytes: Int64
    /// Pixel size of the longest edge, if it could be read.
    public var longEdge: Int?
    /// True when the file already carries our "optimised" marker.
    public var isOptimisedMarker: Bool
    /// True for hidden files and dotfiles.
    public var isHidden: Bool
    /// True when the file is an iCloud placeholder that is not downloaded.
    public var isCloudPlaceholder: Bool

    public init(
        name: String,
        relativePath: String,
        kind: ImageKind,
        bytes: Int64,
        longEdge: Int? = nil,
        isOptimisedMarker: Bool = false,
        isHidden: Bool = false,
        isCloudPlaceholder: Bool = false
    ) {
        self.name = name
        self.relativePath = relativePath
        self.kind = kind
        self.bytes = bytes
        self.longEdge = longEdge
        self.isOptimisedMarker = isOptimisedMarker
        self.isHidden = isHidden
        self.isCloudPlaceholder = isCloudPlaceholder
    }
}

/// Why a file was not processed. Shown in the log so the user can see the rule working.
public enum SkipReason: String, Codable, Sendable, Hashable {
    case hidden
    case cloudPlaceholder
    case notAnImage
    case typeExcluded
    case ignoredByPattern
    case tooSmall
    case tooLarge
    case alreadyOptimised
    case noMatchingAutomation
    case floodGuard
    case animated
    case notSettled

    public var message: String {
        switch self {
        case .hidden: "hidden file"
        case .cloudPlaceholder: "not downloaded from iCloud"
        case .notAnImage: "not an image"
        case .typeExcluded: "type excluded by folder rule"
        case .ignoredByPattern: "matches an ignore pattern"
        case .tooSmall: "smaller than the folder's minimum"
        case .tooLarge: "larger than the folder's maximum"
        case .alreadyOptimised: "already optimised"
        case .noMatchingAutomation: "no automation matches"
        case .floodGuard: "too many files at once"
        case .animated: "multi-frame image"
        case .notSettled: "still being written"
        }
    }
}

/// The matcher's answer for one file.
public enum RuleDecision: Equatable, Sendable {
    case run(automationID: UUID)
    case skip(SkipReason)
}

/// What happened to one file after the pipeline ran.
public enum Outcome: String, Codable, Sendable, Hashable {
    /// The optimised result replaced the original.
    case replaced
    /// The result was larger, so the original was kept.
    case keptLarger
    case failed
}

/// One line in the savings ledger, shown on the dashboard and in the log.
public struct SavingsRecord: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var date: Date
    public var fileName: String
    public var folderPath: String
    public var automationName: String
    public var steps: [Step]
    public var inputKind: ImageKind
    public var outputKind: ImageKind
    public var bytesBefore: Int64
    public var bytesAfter: Int64
    public var engineID: String
    public var outcome: Outcome
    /// Failure detail. Empty when the outcome is not `failed`.
    public var detail: String
    /// How long the work took. `nil` in records written before this was measured.
    public var durationSeconds: Double?

    public init(
        id: UUID = UUID(),
        date: Date = Date(),
        fileName: String,
        folderPath: String,
        automationName: String,
        steps: [Step],
        inputKind: ImageKind,
        outputKind: ImageKind,
        bytesBefore: Int64,
        bytesAfter: Int64,
        engineID: String,
        outcome: Outcome,
        detail: String = "",
        durationSeconds: Double? = nil
    ) {
        self.id = id
        self.date = date
        self.fileName = fileName
        self.folderPath = folderPath
        self.automationName = automationName
        self.steps = steps
        self.inputKind = inputKind
        self.outputKind = outputKind
        self.bytesBefore = bytesBefore
        self.bytesAfter = bytesAfter
        self.engineID = engineID
        self.outcome = outcome
        self.detail = detail
        self.durationSeconds = durationSeconds
    }

    /// Bytes saved by this record. Zero or negative when nothing was saved.
    public var bytesSaved: Int64 {
        outcome == .replaced ? bytesBefore - bytesAfter : 0
    }
}
