# Ultra Mac: folder optimiser and Cleaner (build plan)

Status: ready to build. Every decision is made; there are no open questions.
Research: `mac-cleaner-research.md` (2026-12-10, sections 3, 4 and 7). Clean-room:
Mole (GPL-3.0), Pearcleaner (Commons Clause) and AppCleaner are references for
behaviour only. No code is copied from any of them.

Build and test, from the repo root:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift build
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --filter <SuiteName>
```

## 0. Rules for every worker (read first)

1. Touch **only** the files your package lists. If you think another file
   needs a change, stop and write it in your final report instead.
2. Swift 6 language mode, macOS 15. Every new public type is `Sendable`
   (value types, actors, or `@MainActor` classes). Closures crossing threads
   are `@Sendable`. No `try!`, no force unwraps on file system results, no
   `print` (use `NSLog` only for real failures).
3. No new package dependencies. Frameworks allowed: Foundation, Darwin,
   CryptoKit, ImageIO, CoreGraphics, PDFKit, AVFoundation, Vision, AppKit,
   SwiftUI, ServiceManagement, UniformTypeIdentifiers. External processes
   allowed: `/usr/bin/zip`, `/usr/bin/unzip` (Optimiser archive repack only)
   and the optional `pngquant` already wrapped by `PNGQuantEngine`.
4. Tests use swift-testing (`import Testing`, `@Test`, `#expect`,
   `#require`) and `@testable import UltraMacCore`, like
   `Tests/UltraMacCoreTests/ImagePipelineTests.swift`. Every test works in a
   `TempTree` (WP0) folder and removes it with `defer`. **No test reads or
   writes the user's home, Trash, Applications or UserDefaults.standard.**
   Use `UserDefaults(suiteName: "ultramac.test.\(UUID().uuidString)")`.
   Never call `SystemTrasher` or `FileManager.trashItem` in a test; use
   `FolderTrasher`.
5. UI follows `docs/INTERFACE.md` and `Sources/UltraMacCore/UI/Look.swift`:
   grouped `Form`s with standard controls, text styles (never fixed font
   sizes), `Look.Radius` / `Look.Space` values, `.lookTile(selected:)` for
   tiles, `Confirm.destructive` before anything permanent, title-style
   capitals for buttons and headings, sentence-style for setting names, an
   ellipsis on buttons that ask more before acting. Motion: at most
   `.animation(.smooth(duration: 0.2), value:)` on selection or expansion,
   and none when `@Environment(\.accessibilityReduceMotion)` is true. No
   celebratory animation, no confetti, no "free RAM" or "speed up" button.
6. Keep each package within its line budget. Prefer small private helpers
   over clever generic code.
7. When done: `swift build` and `swift test --filter` your suites must pass,
   then run the full `swift test` once and report the result.

## 1. Architecture

### 1.1 Optimiser: folder batch mode (extends `Sources/UltraMacCore/Optimiser/`)

The watched-folder image pipeline stays exactly as it is. A new on-demand
**batch** mode optimises every supported file in a folder the user picks:

```
Optimiser/Batch/
  BatchModel.swift          WP0  contracts: FileCategory, BatchOptions, BatchFile, results, FileOptimiser protocol
  BatchScanner.swift        WP1  recursive listing + per-file skip reasons
  BatchReplacer.swift       WP1  safe replace: never larger, re-stat, xattrs, dates, marker
  BatchBackup.swift         WP1  backup folder + manifest + restore
  ImageFileOptimiser.swift  WP2  wraps EngineRouter (pngquant if installed, else ImageIO)
  PDFFileOptimiser.swift    WP2  PDFKit re-save, verified page count and text
  TextFileOptimiser.swift   WP2  JSON and SVG minify, verified by re-parsing
  MediaFileOptimiser.swift  WP3  AVFoundation: video to HEVC; WAV/AIFF to Apple Lossless (opt-in)
  ArchiveFileOptimiser.swift WP3 ZIP / Office / EPUB repack with /usr/bin/zip, images inside re-optimised
  ProcessRunner.swift       WP3  internal helper: run a tool with a timeout
  BatchRunner.swift         WP4  scan -> estimate (dry run) or run, bounded concurrency, progress, cancel
  BatchOptimisers.swift     WP13 the default optimiser list
Optimiser/UI/
  OptimiserBatchModel.swift WP4  @Observable view model for the sheet
  OptimiserBatchView.swift  WP4  the sheet + the "Optimise a Folder" form section
```

Flow: pick folder -> `BatchRunner.scan` -> optional `estimate` (dry run,
nothing changes) -> `run` -> per-file `FileOptimiser.optimise` writes a hidden
`.ultramac-batch-<UUID>.<ext>` beside the original -> `BatchReplacer.commit`
(never larger, original unchanged since scan, backup first, xattrs/dates/
permissions copied, `com.ultramac.optimised` marker set) -> results table,
summary, ledger records (so the existing Savings dashboard counts them).

### 1.2 Cleaner: new module (`Sources/UltraMacCore/Cleaner/`)

User space only. No privileged helper, no `sudo`, no shell commands. Reads
what the user can read; with Full Disk Access it sees more (the user is
guided to grant it). Everything that removes a file goes through one type,
`DeletionEngine` (WP5).

```
Cleaner/
  CleanerModule.swift            WP0 (stub) / WP13 (settings view, action)
  Model/CleanerModel.swift       WP0  contracts: risk, categories, items, snapshots, reports, protocols, settings
  Model/CleanerPath.swift        WP0  canonical paths + containment checks
  Scan/DirectorySizer.swift      WP0  allocated size, hard-link aware, cancellable
  Safety/CleanerPathPolicy.swift WP5  allowlisted roots per source, protected paths
  Safety/DeletionEngine.swift    WP5  THE only deleter: re-check, re-stat, Trash, undo
  Safety/Trashers.swift          WP5  SystemTrasher, FolderTrasher, WorkspaceRunningApps
  Safety/OperationLog.swift      WP5  append-only operations log
  Scan/JunkScanner.swift         WP6  caches, logs, Xcode, package managers, Trash, stray downloads
  Scan/LargeOldFinder.swift      WP6  large and old files
  Scan/DuplicateFinder.swift     WP7  size -> partial hash -> full hash, hard-link and clone aware
  Scan/CloneInfo.swift           WP7  APFS clone id via getattrlist
  Scan/SimilarImageFinder.swift  WP7  Vision feature prints
  Apps/AppInventory.swift        WP8  installed apps
  Apps/LeftoverMatcher.swift     WP8  pure name matching (strict / enhanced)
  Apps/LeftoverScanner.swift     WP8  leftovers of one app; orphans of none
  Apps/UninstallPlanner.swift    WP8  app + leftovers -> plan
  System/StartupItems.swift      WP9  launch agents and daemons (read-only)
  System/MemoryStatus.swift      WP9  memory pressure, usage, top processes (read-only)
  Space/SpaceScanner.swift       WP9  folder tree with sizes
  Space/VolumeSpace.swift        WP9  total / free / purgeable / hidden
  Space/TreemapLayout.swift      WP9  squarified treemap (pure)
  Service/CleanerService.swift   WP10 @MainActor @Observable state for every page
  UI/CleanerComponents.swift     WP10 shared rows, banners, formatters
  UI/CleanerOverviewView.swift   WP11 junk scan tiles
  UI/CleanerReviewSheet.swift    WP10 review before anything moves
  UI/CleanerFilesView.swift      WP11 large & old, duplicates, similar photos
  UI/CleanerSettingsSections.swift WP11 module settings (ignore list, FDA, log)
  UI/CleanerAppsView.swift       WP12 uninstaller + orphans
  UI/SpaceMapView.swift          WP12 treemap with keyboard navigation
  UI/CleanerSystemView.swift     WP12 memory + startup items
  UI/CleanerFeatureView.swift    WP13 page switcher in the window toolbar
```

### 1.3 Registration points (existing files touched, and by whom)

| File | Change | Package |
| --- | --- | --- |
| `Sources/UltraMacCore/Module/ModuleCatalog.swift` | add `cleanerID`, `cleaner` entry, append to `all` after `optimiser` | WP0 |
| `Sources/UltraMacCore/Module/ModuleCatalog.swift` | update `optimiser.summary` | WP13 |
| `Tests/UltraMacCoreTests/ModuleCatalogTests.swift` | grouped-order expectation gains `"cleaner"` | WP0 |
| `Sources/UltraMacCore/UI/MainView.swift` | route `cleaner` to `CleanerFeatureView` | WP13 |
| `Sources/UltraMacCore/Optimiser/UI/OptimiserSettingsView.swift` | insert `OptimiserBatchSection` | WP13 |
| `Sources/UltraMacCore/Optimiser/Service/OptimiserService.swift` | add `recordBatch(_:)` | WP13 |
| `Sources/UltraMacCore/Optimiser/OptimiserModule.swift` | summary text | WP13 |
| `Sources/UltraMacCore/Optimiser/Dashboard/PermissionStatus.swift` | Full Disk Access reason mentions Cleaner | WP13 |
| `docs/INTERFACE.md`, `TODO.md` | document the new surfaces | WP13 |

`Sources/UltraMac/AppDelegate.swift` needs **no** change: it registers every
`ModuleCatalog.all` entry already. `HubModel`, `ModuleRegistry`,
`LauncherModel` need no change. The Cleaner entry has
`enabledByDefault: false`, so upgrades do not auto-install it
(`ModuleRegistryInstallTests` and `ModuleUpgradeTests` keep passing).

## 2. Shared contracts (all created in WP0)

WP0 creates these files **exactly** as written (doc comments may be
shortened, signatures may not change). Every other package codes against
them. A worker that needs a contract change stops and reports.

### 2.1 `Sources/UltraMacCore/Optimiser/Batch/BatchModel.swift`

```swift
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
```

### 2.2 `Sources/UltraMacCore/Cleaner/Model/CleanerModel.swift`

```swift
import Darwin
import Foundation

public enum CleanerRisk: Int, Codable, CaseIterable, Comparable, Sendable, Hashable {
    case safe = 0, caution = 1, risky = 2
    public static func < (lhs: CleanerRisk, rhs: CleanerRisk) -> Bool { lhs.rawValue < rhs.rawValue }
    public var title: String {
        switch self {
        case .safe: "Safe to Remove"
        case .caution: "Check First"
        case .risky: "Keep Unless Sure"
        }
    }
}

public enum JunkCategory: String, Codable, CaseIterable, Sendable, Hashable, Identifiable {
    case userCaches, userLogs, xcodeDerivedData, xcodeDeviceSupport, xcodeArchives, simulatorCaches,
         homebrewCache, npmCache, pipCache, yarnCache, cocoaPodsCache, gradleCache,
         trash, mailDownloads, iosBackups, oldInstallers, partialDownloads

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .userCaches: "App Caches"
        case .userLogs: "Logs"
        case .xcodeDerivedData: "Xcode Build Data"
        case .xcodeDeviceSupport: "Xcode Device Support"
        case .xcodeArchives: "Xcode Archives"
        case .simulatorCaches: "Simulator Caches"
        case .homebrewCache: "Homebrew Downloads"
        case .npmCache: "npm Cache"
        case .pipCache: "pip Cache"
        case .yarnCache: "Yarn Cache"
        case .cocoaPodsCache: "CocoaPods Cache"
        case .gradleCache: "Gradle Cache"
        case .trash: "Trash"
        case .mailDownloads: "Mail Downloads"
        case .iosBackups: "iPhone and iPad Backups"
        case .oldInstallers: "Old Installers"
        case .partialDownloads: "Unfinished Downloads"
        }
    }

    /// One sentence: what it is and what happens when it is removed.
    public var detail: String {
        switch self {
        case .userCaches: "Files apps keep to start faster. Apps rebuild them, so the next launch may be slower."
        case .userLogs: "Records apps write about what they did. Apps start new ones."
        case .xcodeDerivedData: "Build products and indexes. Xcode rebuilds them on the next build."
        case .xcodeDeviceSupport: "Debug symbols for devices you connected. Xcode copies them again when a device connects."
        case .xcodeArchives: "Builds you archived for release. They cannot be rebuilt exactly."
        case .simulatorCaches: "Caches of the iOS Simulator. Rebuilt when needed."
        case .homebrewCache: "Downloaded packages Homebrew already installed."
        case .npmCache: "Packages npm downloaded before. Downloaded again when needed."
        case .pipCache: "Packages pip downloaded before. Downloaded again when needed."
        case .yarnCache: "Packages Yarn downloaded before. Downloaded again when needed."
        case .cocoaPodsCache: "Pods CocoaPods downloaded before. Downloaded again when needed."
        case .gradleCache: "Gradle dependencies and build caches. Stop Gradle first; the next build downloads them again."
        case .trash: "Items already in the Trash. Removing them is permanent."
        case .mailDownloads: "Attachments Mail saved when you opened them. The messages keep their attachments."
        case .iosBackups: "Backups of your devices. Removing one cannot be undone once the Trash is emptied."
        case .oldInstallers: "Disk images and installer packages in Downloads, untouched for 30 days."
        case .partialDownloads: "Downloads that never finished, untouched for 7 days."
        }
    }

    public var symbol: String {
        switch self {
        case .userCaches: "shippingbox"
        case .userLogs: "doc.text"
        case .xcodeDerivedData, .xcodeDeviceSupport, .xcodeArchives, .simulatorCaches: "hammer"
        case .homebrewCache, .npmCache, .pipCache, .yarnCache, .cocoaPodsCache, .gradleCache: "terminal"
        case .trash: "trash"
        case .mailDownloads: "envelope"
        case .iosBackups: "iphone"
        case .oldInstallers: "opticaldiscdrive"
        case .partialDownloads: "arrow.down.circle.dotted"
        }
    }

    public var risk: CleanerRisk {
        switch self {
        case .userCaches, .userLogs, .xcodeDerivedData, .simulatorCaches,
             .homebrewCache, .npmCache, .pipCache, .yarnCache, .cocoaPodsCache: .safe
        case .xcodeDeviceSupport, .gradleCache, .trash, .mailDownloads, .oldInstallers, .partialDownloads: .caution
        case .xcodeArchives, .iosBackups: .risky
        }
    }

    /// Only safe categories start selected.
    public var selectedByDefault: Bool { risk == .safe }

    /// Items already in the Trash can only be removed permanently.
    public var requiresPermanentDelete: Bool { self == .trash }

    /// Bundle id of the app that owns these files; the engine skips them while it runs.
    public var ownerBundleID: String? {
        switch self {
        case .xcodeDerivedData, .xcodeDeviceSupport, .xcodeArchives: "com.apple.dt.Xcode"
        case .simulatorCaches: "com.apple.iphonesimulator"
        case .mailDownloads: "com.apple.mail"
        default: nil
        }
    }

    /// Folders, relative to the home folder, whose DIRECT children are this category's items.
    /// The deletion engine refuses an item of this category anywhere else.
    public var relativeRoots: [String] {
        switch self {
        case .userCaches: ["Library/Caches"]
        case .userLogs: ["Library/Logs"]
        case .xcodeDerivedData: ["Library/Developer/Xcode/DerivedData"]
        case .xcodeDeviceSupport: ["Library/Developer/Xcode/iOS DeviceSupport", "Library/Developer/Xcode/watchOS DeviceSupport",
                                   "Library/Developer/Xcode/tvOS DeviceSupport", "Library/Developer/Xcode/visionOS DeviceSupport"]
        case .xcodeArchives: ["Library/Developer/Xcode/Archives"]
        case .simulatorCaches: ["Library/Developer/CoreSimulator/Caches"]
        case .homebrewCache: ["Library/Caches/Homebrew"]
        case .npmCache: [".npm"]
        case .pipCache, .yarnCache, .cocoaPodsCache: ["Library/Caches"]
        case .gradleCache: [".gradle"]
        case .trash: [".Trash"]
        case .mailDownloads: ["Library/Containers/com.apple.mail/Data/Library/Mail Downloads"]
        case .iosBackups: ["Library/Application Support/MobileSync/Backup"]
        case .oldInstallers, .partialDownloads: ["Downloads"]
        }
    }
}

/// Where app leftovers live, relative to home. Items are always DIRECT children.
public enum LeftoverLocations {
    public static let relativeRoots: [String] = [
        "Library/Application Support", "Library/Caches", "Library/Containers", "Library/Group Containers",
        "Library/Preferences", "Library/Preferences/ByHost", "Library/Saved Application State",
        "Library/HTTPStorages", "Library/WebKit", "Library/Cookies", "Library/Logs",
        "Library/LaunchAgents", "Library/Application Scripts",
    ]
}

public enum MatchTier: String, Codable, CaseIterable, Sendable, Hashable {
    /// Bundle id only. Default.
    case strict
    /// Also the app's name. Matches are shown as "Check First" and never preselected.
    case enhanced
}

/// Where an item came from. Decides which roots the engine allows it under.
public enum CleanableSource: Codable, Hashable, Sendable {
    case junk(JunkCategory)
    case largeFile
    case oldFile
    /// `copies` = number of files in the whole group. The engine always keeps at least one.
    case duplicate(groupID: String, copies: Int)
    case similarImage(groupID: String, copies: Int)
    case appBundle(bundleID: String)
    case appLeftover(bundleID: String)
    case orphan
}

/// What an item looked like when it was reviewed. Compared again right before deleting.
public struct ItemSnapshot: Codable, Hashable, Sendable {
    public let device: Int64
    public let inode: UInt64
    public let isDirectory: Bool
    public let isSymlink: Bool
    public let size: Int64
    public let modified: Date

    public init(device: Int64, inode: UInt64, isDirectory: Bool, isSymlink: Bool, size: Int64, modified: Date) {
        self.device = device
        self.inode = inode
        self.isDirectory = isDirectory
        self.isSymlink = isSymlink
        self.size = size
        self.modified = modified
    }

    /// `lstat` of the path (does not follow a final symlink). nil when missing.
    public static func capture(_ url: URL) -> ItemSnapshot? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        let type = info.st_mode & S_IFMT
        let seconds = TimeInterval(info.st_mtimespec.tv_sec) + TimeInterval(info.st_mtimespec.tv_nsec) / 1_000_000_000
        return ItemSnapshot(
            device: Int64(info.st_dev),
            inode: UInt64(info.st_ino),
            isDirectory: type == S_IFDIR,
            isSymlink: type == S_IFLNK,
            size: Int64(info.st_size),
            modified: Date(timeIntervalSince1970: seconds)
        )
    }

    /// Same item as reviewed. Folders: same device, inode and type (apps keep writing into
    /// cache folders). Files and links: also the same size and modification date.
    public func matches(_ now: ItemSnapshot) -> Bool {
        guard device == now.device, inode == now.inode,
              isDirectory == now.isDirectory, isSymlink == now.isSymlink else { return false }
        if isDirectory { return true }
        return size == now.size && abs(modified.timeIntervalSince(now.modified)) < 0.001
    }
}

/// One thing the user may remove. `url` is always canonical (see `CleanerPath.canonical`).
public struct CleanableItem: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public let url: URL
    public let name: String
    public let source: CleanableSource
    public let risk: CleanerRisk
    /// On-disk bytes (hard links counted once). Clone savings are not known here.
    public let allocatedBytes: Int64
    public let snapshot: ItemSnapshot
    public let ownerBundleID: String?
    public let note: String
    public let lastUsed: Date?

    public init(id: UUID = UUID(), url: URL, name: String? = nil, source: CleanableSource, risk: CleanerRisk,
                allocatedBytes: Int64, snapshot: ItemSnapshot, ownerBundleID: String? = nil,
                note: String = "", lastUsed: Date? = nil) {
        self.id = id
        self.url = url
        self.name = name ?? url.lastPathComponent
        self.source = source
        self.risk = risk
        self.allocatedBytes = allocatedBytes
        self.snapshot = snapshot
        self.ownerBundleID = ownerBundleID
        self.note = note
        self.lastUsed = lastUsed
    }

    /// Builds an item for an existing path: canonicalises it, snapshots it and sizes it.
    /// nil when the path is missing or cannot be canonicalised.
    public static func make(url: URL, source: CleanableSource, risk: CleanerRisk, sizer: DirectorySizer,
                            name: String? = nil, ownerBundleID: String? = nil, note: String = "",
                            lastUsed: Date? = nil) async -> CleanableItem? {
        guard let canonical = CleanerPath.canonical(url),
              let snapshot = ItemSnapshot.capture(canonical) else { return nil }
        let totals = await sizer.size(of: canonical)
        return CleanableItem(url: canonical, name: name, source: source, risk: risk,
                             allocatedBytes: totals.allocated, snapshot: snapshot,
                             ownerBundleID: ownerBundleID, note: note, lastUsed: lastUsed)
    }
}

public enum DeletionMode: String, Codable, Sendable, Hashable {
    case trash, permanent
}

public enum DeletionSkipReason: String, Codable, CaseIterable, Sendable, Hashable {
    case notCanonical, symlinkInPath, outsideAllowedRoots, protectedPath, ignoredByUser, changedSinceScan,
         missing, ownerRunning, alreadyInTrash, permanentNotAllowed, appleApp, lastCopy, noPermission, failed

    public var message: String {
        switch self {
        case .notCanonical: "The path is not a plain absolute path."
        case .symlinkInPath: "A folder on the way is a link, so the real place could differ."
        case .outsideAllowedRoots: "Not in a place Cleaner removes things from."
        case .protectedPath: "Protected: system, iCloud, libraries or Ultra Mac's own data."
        case .ignoredByUser: "On your ignore list."
        case .changedSinceScan: "Changed since the scan. Scan again to include it."
        case .missing: "Already gone."
        case .ownerRunning: "Its app is open. Quit the app and try again."
        case .alreadyInTrash: "Already in the Trash. Use Empty Trash Items instead."
        case .permanentNotAllowed: "Only items already in the Trash are removed permanently."
        case .appleApp: "Apple apps are part of macOS."
        case .lastCopy: "The last copy is always kept."
        case .noPermission: "Needs an administrator. Drag it to the Trash in Finder."
        case .failed: "macOS refused."
        }
    }
}

public struct DeletionRecord: Codable, Hashable, Sendable, Identifiable {
    /// The `CleanableItem.id`.
    public let id: UUID
    public let originalPath: String
    /// Where it went in the Trash. nil for permanent deletes and dry runs.
    public let trashedPath: String?
    public let bytes: Int64

    public init(id: UUID, originalPath: String, trashedPath: String?, bytes: Int64) {
        self.id = id
        self.originalPath = originalPath
        self.trashedPath = trashedPath
        self.bytes = bytes
    }
}

public struct DeletionSkip: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public let path: String
    public let reason: DeletionSkipReason
    public let detail: String

    public init(id: UUID, path: String, reason: DeletionSkipReason, detail: String = "") {
        self.id = id
        self.path = path
        self.reason = reason
        self.detail = detail
    }
}

public struct DeletionReport: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public let date: Date
    public let mode: DeletionMode
    public let dryRun: Bool
    public var removed: [DeletionRecord]
    public var skipped: [DeletionSkip]

    public init(id: UUID = UUID(), date: Date = Date(), mode: DeletionMode, dryRun: Bool,
                removed: [DeletionRecord] = [], skipped: [DeletionSkip] = []) {
        self.id = id
        self.date = date
        self.mode = mode
        self.dryRun = dryRun
        self.removed = removed
        self.skipped = skipped
    }

    public var bytesFreed: Int64 { removed.reduce(0) { $0 + $1.bytes } }
    public var canUndo: Bool { !dryRun && mode == .trash && removed.contains { $0.trashedPath != nil } }
}

/// Moves an item to a trash and says where it went.
public protocol Trashing: Sendable {
    func trash(_ url: URL) throws -> URL
}

public protocol RunningAppChecking: Sendable {
    func isRunning(bundleID: String) -> Bool
}

/// The Cleaner's pages, in toolbar order.
public enum CleanerSection: String, CaseIterable, Sendable, Hashable {
    case overview, files, apps, space, system, settings
    public var title: String {
        switch self {
        case .overview: "Overview"
        case .files: "Files"
        case .apps: "Apps"
        case .space: "Space"
        case .system: "System"
        case .settings: "Settings"
        }
    }
}

/// Saved as JSON under `CleanerSettings.key`.
public struct CleanerSettings: Codable, Hashable, Sendable {
    public static let key = "funmac.cleaner.settings"

    /// Absolute paths never offered for removal (the item or anything inside it).
    public var ignoredPaths: [String]
    public var selectedCategories: Set<JunkCategory>
    public var largeFileMinMB: Int
    public var oldFileDays: Int
    /// Absolute folders searched for duplicates. Empty means Downloads, Documents and Desktop.
    public var duplicateRoots: [String]
    public var duplicateMinKB: Int
    public var findSimilarImages: Bool
    public var matchTier: MatchTier

    public init(
        ignoredPaths: [String] = [],
        selectedCategories: Set<JunkCategory> = Set(JunkCategory.allCases.filter(\.selectedByDefault)),
        largeFileMinMB: Int = 100,
        oldFileDays: Int = 365,
        duplicateRoots: [String] = [],
        duplicateMinKB: Int = 100,
        findSimilarImages: Bool = true,
        matchTier: MatchTier = .strict
    ) {
        self.ignoredPaths = ignoredPaths
        self.selectedCategories = selectedCategories
        self.largeFileMinMB = largeFileMinMB
        self.oldFileDays = oldFileDays
        self.duplicateRoots = duplicateRoots
        self.duplicateMinKB = duplicateMinKB
        self.findSimilarImages = findSimilarImages
        self.matchTier = matchTier
    }
}
```

### 2.3 `Sources/UltraMacCore/Cleaner/Model/CleanerPath.swift`

```swift
import Darwin
import Foundation

public enum CleanerPath {
    /// `realpath(3)` of an existing path. nil when it does not exist.
    public static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// The canonical form of `url`: absolute, no `.`/`..` components, parent folder fully
    /// resolved with `realpath`, last component kept as is (so a symlink item stays the link,
    /// never its target). nil for relative paths, `/`, dot components, or an unresolvable parent.
    public static func canonical(_ url: URL) -> URL? {
        guard url.isFileURL else { return nil }
        let path = url.path
        guard path.hasPrefix("/"), path != "/" else { return nil }
        let components = path.split(separator: "/", omittingEmptySubsequences: true)
        guard !components.isEmpty, !components.contains(where: { $0 == "." || $0 == ".." }) else { return nil }
        let name = String(components.last!)
        let parent = "/" + components.dropLast().joined(separator: "/")
        guard let resolvedParent = realPath(parent) else { return nil }
        let base = resolvedParent == "/" ? "" : resolvedParent
        return URL(fileURLWithPath: base + "/" + name)
    }

    /// Path components compared case-insensitively after Unicode canonical composition (APFS default).
    static func key(_ url: URL) -> [String] {
        url.standardizedFileURL.path
            .split(separator: "/", omittingEmptySubsequences: true)
            .map { String($0).precomposedStringWithCanonicalMapping.lowercased() }
    }

    /// True when `child` is strictly inside `parent`.
    public static func isInside(_ child: URL, _ parent: URL) -> Bool {
        let c = key(child), p = key(parent)
        return c.count > p.count && Array(c.prefix(p.count)) == p
    }

    public static func isSameOrInside(_ child: URL, _ parent: URL) -> Bool {
        key(child) == key(parent) || isInside(child, parent)
    }

    /// Number of components between `parent` and `child` (1 = direct child). nil when not inside.
    public static func depth(of child: URL, in parent: URL) -> Int? {
        guard isInside(child, parent) else { return nil }
        return key(child).count - key(parent).count
    }

    /// `~/…` for display.
    public static func display(_ url: URL) -> String {
        (url.path as NSString).abbreviatingWithTildeInPath
    }
}
```

### 2.4 `Sources/UltraMacCore/Cleaner/Scan/DirectorySizer.swift`

Public API (WP0 implements it; ~90 lines):

```swift
public struct SizeTotals: Hashable, Sendable {
    public var allocated: Int64 = 0     // st_blocks * 512, hard links once
    public var logical: Int64 = 0       // st_size
    public var files: Int = 0
    public var dataless: Int = 0        // iCloud placeholders (st_flags & 0x40000000, SF_DATALESS)
    public var unreadable: Int = 0      // folders the enumerator could not open
    public init() {}
}

public actor DirectorySizer {
    public init()
    /// Recursive size of a file or folder. Never follows symlinks (a link counts its own blocks).
    /// Files with st_nlink > 1 are counted once per (st_dev, st_ino) across every call on this
    /// sizer, until `forgetSeenLinks()`. Checks `Task.isCancelled` every 500 entries and returns
    /// the partial total when cancelled.
    public func size(of url: URL) -> SizeTotals
    public func forgetSeenLinks()
}
```

Implementation rules: `lstat` the root; if not a directory, return that one
entry. Otherwise `FileManager.default.enumerator(at:includingPropertiesForKeys: [], options: [], errorHandler:)`
(do **not** skip hidden files or package contents); the error handler
increments `unreadable` (use a small `final class Counter` box) and returns
`true`. For every entry `lstat(entry.path)`; skip directories' own blocks;
count regular files and symlinks. Declare
`private let sfDataless: UInt32 = 0x40000000`.

### 2.5 `Sources/UltraMacCore/Cleaner/CleanerModule.swift` (stub)

```swift
import SwiftUI

/// The Cleaner as a hub module. It does no background work; its pages run scans on demand.
@MainActor
public final class CleanerModule: FunModule {
    public static let moduleID = "cleaner"
    public static let summaryText = "Finds caches, leftovers, duplicates and large files, shows what fills your disk, and moves only what you choose to the Trash."

    public let id = CleanerModule.moduleID
    public let name = "Cleaner"
    public let symbol = "bubbles.and.sparkles"
    public let summary = CleanerModule.summaryText
    public let category: ModuleCategory = .files
    public let enabledByDefault = false

    public var actions: [FunAction] { [] }

    public init() {}

    public func start(context: ActionContext) {}
    public func stop() {}
}
```

### 2.6 Test helper `Tests/UltraMacCoreTests/TempTree.swift`

```swift
import Darwin
import Foundation

/// A throwaway folder for file tests. `root` is canonical (`/private/var/…`), so
/// path-safety checks see no symlinked ancestors. Call `remove()` in a `defer`.
struct TempTree {
    let root: URL

    init(_ label: String = "tree") throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("ultramac-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        guard let real = realpath(base.path, nil) else { throw CocoaError(.fileNoSuchFile) }
        defer { free(real) }
        root = URL(fileURLWithPath: String(cString: real), isDirectory: true)
    }

    func url(_ relative: String) -> URL { root.appendingPathComponent(relative) }

    @discardableResult
    func dir(_ relative: String) throws -> URL {
        let url = url(relative)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Writes `bytes` bytes. `random: true` writes incompressible data.
    @discardableResult
    func file(_ relative: String, bytes: Int, fill: UInt8 = 0x41, random: Bool = false, modified: Date? = nil) throws -> URL {
        let url = url(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = random ? Data((0..<bytes).map { _ in UInt8.random(in: 0...255) }) : Data(repeating: fill, count: bytes)
        try data.write(to: url)
        if let modified { try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path) }
        return url
    }

    @discardableResult
    func text(_ relative: String, _ contents: String) throws -> URL {
        let url = url(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
        return url
    }

    @discardableResult
    func symlink(_ relative: String, to destination: URL) throws -> URL {
        let url = url(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: destination)
        return url
    }

    @discardableResult
    func hardLink(_ relative: String, to existing: URL) throws -> URL {
        let url = url(relative)
        try FileManager.default.linkItem(at: existing, to: url)
        return url
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}
```

## 3. Work packages

Dependency waves (each wave runs in parallel; a wave starts when the
previous one is merged and `swift build` passes):

| Wave | Packages | Needs |
| --- | --- | --- |
| 0 | WP0 Foundation | nothing |
| 1 | WP1, WP2, WP3, WP5, WP6, WP7, WP8, WP9 | WP0 |
| 2 | WP4 (needs WP1), WP10 (needs WP5–WP9) | wave 1 |
| 3 | WP11, WP12 | WP10 |
| 4 | WP13 Integration | everything |

No two packages create or edit the same file. Budgets are lines of new
source Swift (tests not counted).

---

### WP0 Foundation (contracts and registration) — budget 650

**Creates**
- `Sources/UltraMacCore/Optimiser/Batch/BatchModel.swift` (section 2.1, verbatim)
- `Sources/UltraMacCore/Cleaner/Model/CleanerModel.swift` (2.2, verbatim)
- `Sources/UltraMacCore/Cleaner/Model/CleanerPath.swift` (2.3, verbatim)
- `Sources/UltraMacCore/Cleaner/Scan/DirectorySizer.swift` (2.4)
- `Sources/UltraMacCore/Cleaner/CleanerModule.swift` (2.5, verbatim)
- `Tests/UltraMacCoreTests/TempTree.swift` (2.6, verbatim)
- `Tests/UltraMacCoreTests/CleanerFoundationTests.swift`
- `Tests/UltraMacCoreTests/BatchModelTests.swift`

**Edits**
- `Sources/UltraMacCore/Module/ModuleCatalog.swift`: add after the optimiser entry
  ```swift
  public static let cleanerID = CleanerModule.moduleID

  public static let cleaner = ModuleCatalogEntry(
      id: cleanerID,
      name: "Cleaner",
      symbol: "bubbles.and.sparkles",
      summary: CleanerModule.summaryText,
      category: .files,
      enabledByDefault: false,
      factory: { _ in CleanerModule() }
  )
  ```
  and change `all` to
  `[dictation, poke, hyper, clipboard, emoji, writing, screenshot, optimiser, cleaner, wallpaper, lidFold]`.
- `Tests/UltraMacCoreTests/ModuleCatalogTests.swift`, in
  `testGroupedEmptyQueryReturnsEverythingInCategoryOrder`: the expected id
  list ends `"lid-fold", "optimiser", "cleaner"]`.

**Tests**
- `BatchModelTests`: `FileCategory(pathExtension:)` for `JPG`, `.pdf`, `docx`,
  `zip`, `svg`, `json`, `wav`, `txt` (→ `.other`); `isWorthReplacing`
  (1000→900 false at 1024 B minimum; 100_000→97_000 true; 100_000→99_000
  false at 2 %; equal or larger false); `BatchSummary.from` counts and
  `savedByCategory`; `BatchEstimate.byRunning` with a tiny private fake
  optimiser that writes 10 bytes returns 10 and leaves no temp folder.
- `CleanerFoundationTests` (all in `TempTree`):
  `canonicalResolvesParentButKeepsSymlinkItem` (a link inside the tree
  canonicalises to itself, not its target); `canonicalRejectsDotDotAndRelative`;
  `canonicalOfPathUnderSymlinkedFolderDiffers` (folder link `L -> real`,
  `canonical(L/file).path == real/file`); `isInsideIsCaseInsensitiveAndStrict`;
  `depthCountsComponents`; `snapshotMatchesFolderAfterNewChild` (true) and
  `snapshotFailsFileAfterRewrite` (false after writing different size);
  `sizerCountsHardLinksOnce` (file 100_000 B + hard link: allocated of folder
  ≈ one file's blocks); `sizerDoesNotFollowSymlinks` (link to a 1 MB file
  outside the folder adds < 16 KB); `allJunkCategoriesHaveRoots`;
  `onlySafeCategoriesSelectedByDefault`; `cleanerEntryBuildsCleanerModule`
  (catalog entry `cleaner` → `CleanerModule`, category `.files`,
  `enabledByDefault == false`).

**Acceptance**: `swift build` and the full `swift test` pass (including the
existing `ModuleRegistryInstallTests`, `ModuleUpgradeTests`, `HubModelTests`).

---

### WP1 Batch core: scanner, replacer, backup — budget 480 — needs WP0

**Creates**
- `Sources/UltraMacCore/Optimiser/Batch/BatchScanner.swift`
- `Sources/UltraMacCore/Optimiser/Batch/BatchReplacer.swift`
- `Sources/UltraMacCore/Optimiser/Batch/BatchBackup.swift`
- `Tests/UltraMacCoreTests/BatchScannerTests.swift`
- `Tests/UltraMacCoreTests/BatchReplacerTests.swift`

**API**

```swift
/// What a file looked like at one moment. Changes when it is saved over or replaced.
public struct BatchFileSignature: Equatable, Sendable {
    public let size: Int64
    public let modified: Date
    public let inode: UInt64
    public init?(url: URL)   // lstat; nil when missing
}

public enum BatchScanner {
    /// Every regular file under `folder` (recursive), split into files to work on and files left alone.
    public static func scan(folder: URL, options: BatchOptions, optimisers: [any FileOptimiser])
        throws -> (files: [BatchFile], skipped: [BatchItemResult])
}

public actor BatchBackup {
    public static var defaultRoot: URL   // Application Support/FunMac/Optimiser/Backups
    /// This run's folder: `<root>/<yyyy-MM-dd HH.mm.ss>` (a ` 2`, ` 3` suffix if taken). Created lazily.
    public let folder: URL
    public init(root: URL = BatchBackup.defaultRoot, date: Date = Date())
    /// Copies `original` to `folder/files/<relativePath>` and records it in `folder/manifest.json`.
    public func save(_ original: URL, relativePath: String) throws -> URL
    /// Records where the result ended up when the name changed.
    public func recordFinal(originalPath: String, finalPath: String)
    public func entries() -> [BatchBackupEntry]
    public var manifestURL: URL { get }
    public static func load(manifest: URL) throws -> [BatchBackupEntry]
    /// Puts originals back. A current file is replaced only if it still carries the optimised marker
    /// (so later edits by the user are never overwritten); others are listed in `skipped`.
    public static func restore(manifest: URL) -> (restored: Int, skipped: [String])
    /// Manifest URLs of every run under `root`, newest first.
    public static func runs(root: URL = BatchBackup.defaultRoot) -> [URL]
    public static func deleteRun(manifest: URL) throws
}

public struct BatchBackupEntry: Codable, Hashable, Sendable {
    public var originalPath: String
    public var backupPath: String
    public var finalPath: String
    public var bytes: Int64
    public var date: Date
}

public struct BatchReplacer: Sendable {
    public init(backup: BatchBackup?)
    /// Puts `result` (a finished file beside `file.url`) in place of the original when worth it.
    /// Always deletes `result` when it is not used.
    public func commit(result: URL, file: BatchFile, before: BatchFileSignature, options: BatchOptions)
        async -> (outcome: BatchOutcome, finalURL: URL, backupPath: String?)
}
```

**BatchScanner rules** (in this order, first match wins, each produces a
`BatchItemResult` with `.skipped(reason)`):
1. Enumerate with `FileManager.default.enumerator(at:includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey, .ubiquitousItemDownloadingStatusKey, .isHiddenKey], options: options.includeHidden ? [.skipsPackageDescendants] : [.skipsPackageDescendants, .skipsHiddenFiles])`.
2. Names starting `.ultramac-` are ignored entirely (our temp files), never listed.
3. Symlink → `.symlink`. Not a regular file → ignored (not listed).
4. `lstat`: `st_nlink > 1` → `.hardLinked`; `st_flags & UF_IMMUTABLE` (0x2) → `.locked`; `st_flags & 0x40000000` or downloading status not `.current` or name ends `.icloud` → `.cloudPlaceholder`.
5. Category `.other` → `.unsupported`. Category not in `options.categories` → `.categoryOff`.
6. No optimiser with `isAvailable && categories.contains(category)` → `.unsupported`.
7. `maxFileBytes` exceeded → `.tooLarge`.
8. `skipAlreadyOptimised && FileFactsReader.hasMarker(url)` → `.alreadyOptimised`.
9. Parent folder or file not writable (`FileManager.isWritableFile`) → `.noPermission`.
10. Otherwise a `BatchFile` (relative path via `FileFactsReader.relativePath(of:in:)`).
Sort `files` by `relativePath`. Throws only when `folder` cannot be listed.

**BatchReplacer.commit steps** (exact order):
1. `after = size(result)`. If `!options.isWorthReplacing(before: file.bytes, after: after)`: remove `result`, return `.skipped(.notSmaller)`.
2. `BatchFileSignature(url: file.url) != before` → remove result, `.skipped(.changedDuringRun)`.
3. `XattrCopy.copyAll(from: file.url, to: result)`; copy `.posixPermissions`; if `preserveDates`, set `.creationDate` and `.modificationDate` of the original on `result`; `FileFactsReader.setMarker(result)`.
4. If a backup is given: `try await backup.save(file.url, relativePath: file.relativePath)`; on error remove result, return `.failed("Could not keep a copy of the original: …")`. Never replace without the backup when backup mode is on.
5. Same extension (case-insensitive): `try FileManager.default.replaceItemAt(file.url, withItemAt: result)`; final = `file.url`. Different extension: move `result` to the first free sibling `name.ext`, `name 2.ext`, … (never overwrite; retry on `CocoaError.fileWriteFileExists` up to 20 times), then `removeItem(at: file.url)`, then `backup.recordFinal`.
6. Re-apply dates (step 3) and the marker on the final URL (replace can reset them).
7. Return `.replaced(bytesAfter: size(final))`. Any thrown error: remove result if still there, `.failed(String(describing: error))`.

**Tests** (all in `TempTree`)
- Scanner: a tree with `a.png`, `sub/b.pdf`, `.hidden.png`, `notes.txt`, a symlink, a hard-linked pair, a `.ultramac-x.png`, an already-marked png; options with `.image` and `.pdf`; fake optimiser(s) declared in the test. Expect files = `a.png`, `sub/b.pdf`; skipped reasons `.symlink`, `.hardLinked` (both names), `.unsupported` (txt), `.alreadyOptimised`; hidden and `.ultramac-` absent. `categoryOff` when `.pdf` removed from options. `tooLarge` with `maxFileBytes: 10`.
- Replacer: smaller result replaces and keeps an xattr set on the original (`com.apple.metadata:kMDItemWhereFroms` style custom name `com.ultramac.test`), keeps modification date (±1 s), sets marker; larger result is removed and original bytes unchanged (`.notSmaller`); original rewritten after `before` → `.changedDuringRun`, original content intact; with backup: backup file exists with original bytes and manifest has 1 entry; `restore` puts the original back; restore skips a file whose marker was removed (user edited it); format change (`a.wav` → result `.m4a`): original gone, `a.m4a` exists, manifest `finalPath` updated.

**Acceptance**: suites pass; no file outside the `TempTree` is created
except under the backup root passed in (tests pass a `TempTree` root).

---

### WP2 Image, PDF and text optimisers — budget 450 — needs WP0

**Creates**
- `Sources/UltraMacCore/Optimiser/Batch/ImageFileOptimiser.swift`
- `Sources/UltraMacCore/Optimiser/Batch/PDFFileOptimiser.swift`
- `Sources/UltraMacCore/Optimiser/Batch/TextFileOptimiser.swift`
- `Tests/UltraMacCoreTests/BatchOptimiserTests.swift`

**API**
```swift
public struct ImageFileOptimiser: FileOptimiser {
    public let id = "batch-image"
    public let categories: Set<FileCategory> = [.image]
    public var isAvailable: Bool { true }
    public init(router: EngineRouter = EngineRouter(engines: [PNGQuantEngine(), AppleImageEngine()]))
}
public struct PDFFileOptimiser: FileOptimiser {
    public let id = "batch-pdf"
    public let categories: Set<FileCategory> = [.pdf]
    public var isAvailable: Bool { true }
    public init()
}
public struct TextFileOptimiser: FileOptimiser {
    public let id = "batch-text"
    public let categories: Set<FileCategory> = [.json, .svg]
    public var isAvailable: Bool { true }
    public init()
    /// Removes whitespace outside strings. Returns nil for invalid JSON.
    public static func minifyJSON(_ data: Data) -> Data?
    /// Conservative SVG minify (rules below). Returns nil when the result does not parse.
    public static func minifySVG(_ data: Data) -> Data?
}
```

**Image rules**: `kind = ImageKind(pathExtension:)`; `.other` → `BatchSkip(.unsupported)`.
`CGImageSourceGetCount > 1` → `BatchSkip(.animated)` (the Apple engine
writes one frame only; never lose animation). Steps:
`[.optimise(options.quality)] + (options.stripImageMetadata ? [.stripMetadata] : [])`.
For each step pick `router.engine(for:on:)`; none → `BatchSkip(.unsupported)`
(for example WebP or AVIF, which ImageIO cannot write). Intermediate files go
to a temp folder with the same extension; the last step writes `output`.
Engines throw `EngineError`; let it propagate (the runner records `.failed`).

**PDF rules**:
1. `PDFDocument(url:)` nil → throw `EngineError("Not a readable PDF")`.
2. `isEncrypted || isLocked` → `BatchSkip(.encrypted)`.
3. Raw bytes (`Data(contentsOf:options: .mappedIfSafe)`) contain `/ByteRange` or `/Type /Sig` or `/Type/Sig` → `BatchSkip(.signed)` (re-saving breaks signatures).
4. Write options: `.smaller` → `[.saveImagesAsJPEGOption: true, .optimizeImagesForScreenOption: true]`; `.nearLossless` → `[:]` (plain re-save drops unused objects). `write(to: output, withOptions:)` false → `EngineError("PDFKit could not save")`.
5. Verify: reopen output; `pageCount` equal, and for documents with ≤ 300 pages every page's `string` (nil treated as "") equal to the input's. Mismatch → delete output, throw `EngineError("The optimised PDF lost content, so the original was kept")`.

**JSON minify**: one pass over bytes; inside a string copy everything,
honouring `\` escapes; outside strings drop bytes `0x20 0x09 0x0A 0x0D`.
Verify `JSONSerialization.jsonObject(with:options: [.fragmentsAllowed])` of
input and output are `NSObject.isEqual`; otherwise nil. Skip files > 50 MB
(`BatchSkip(.tooLarge)`); invalid JSON → `BatchSkip(.unsupported)`.

**SVG minify** (all three, conservative):
1. Remove `<!-- … -->` comments, only when the file has no `<![CDATA[`.
2. Delete whitespace-only runs between `>` and `<`, only when the file
   contains none of `<text`, `<tspan`, `<textPath`, `<style`, `<script`,
   `<foreignObject`, `xml:space`.
3. Trim leading and trailing whitespace. Never touch the `<?xml …?>` line.
Verify: `XMLParser` parses the output and its element count equals the
input's (count in a tiny `NSObject, XMLParserDelegate` counter class). Fail → nil.
`optimise`: minify returns nil → `BatchSkip(.unsupported)`; same size →
write it anyway (the replacer rejects it as not smaller).

**Tests**: noisy 400×400 JPEG at quality 1.0 shrinks with `.nearLossless`
(reuse the drawing approach of `ImagePipelineTests.writeImage`); animated GIF
(2 frames via `CGImageDestination`) throws `BatchSkip(.animated)`; WebP path
(write any bytes named `x.webp`) throws `.unsupported` or `EngineError`
(either is fine; assert it does not produce output); PDF made with
`PDFDocument` + `PDFPage(image:)` of a noisy image → `.smaller` output
exists, same page count; a PDF file whose bytes include `/ByteRange` →
`.signed`; JSON `{ "a" : [1, 2 ], "s": "x y\\" z" }` minifies to
`{"a":[1,2],"s":"x y\" z"}`; invalid JSON → nil; SVG with a comment and
indentation shrinks and still parses; SVG with `<text>` keeps its inner
whitespace; `estimate` on the JPEG returns less than its size.

**Acceptance**: suite passes; inputs are byte-identical after every test
(assert with `Data(contentsOf:)` comparisons).

---

### WP3 Media and archive optimisers — budget 560 — needs WP0

**Creates**
- `Sources/UltraMacCore/Optimiser/Batch/MediaFileOptimiser.swift`
- `Sources/UltraMacCore/Optimiser/Batch/ArchiveFileOptimiser.swift`
- `Sources/UltraMacCore/Optimiser/Batch/ProcessRunner.swift`
- `Tests/UltraMacCoreTests/MediaFileOptimiserTests.swift`
- `Tests/UltraMacCoreTests/ArchiveFileOptimiserTests.swift`

**API**
```swift
public struct MediaFileOptimiser: FileOptimiser {
    public let id = "batch-media"
    public let categories: Set<FileCategory> = [.video, .audio]
    public var isAvailable: Bool { true }
    public init()
    public func outputExtension(for input: URL, options: BatchOptions) -> String   // wav/aif/aiff -> "m4a" when allowFormatChange, else input's
    public func estimate(input: URL, options: BatchOptions) async throws -> Int64     // video: export session estimate
}

public struct ArchiveFileOptimiser: FileOptimiser {
    public let id = "batch-archive"
    public let categories: Set<FileCategory> = [.archive, .officeDocument]
    public var isAvailable: Bool   // both /usr/bin/zip and /usr/bin/unzip are executable
    /// `imageOptimiser` re-optimises PNG and JPEG files inside the archive when given.
    public init(imageOptimiser: (any FileOptimiser)? = nil)
}

/// Internal. Runs a tool and waits, killing it after `timeout`.
enum ProcessRunner {
    struct Output: Sendable { let status: Int32; let stdout: Data; let stderr: String }
    static func run(_ executable: URL, _ arguments: [String], in directory: URL? = nil,
                    stdin: Data? = nil, timeout: Duration = .seconds(300)) throws -> Output
}
```

**ProcessRunner**: stderr goes to a temp file (read after exit); stdout is a
`Pipe` read with `readDataToEndOfFile()` before `waitUntilExit()` (avoids the
64 KB pipe deadlock); stdin written then closed when given; a
`DispatchWorkItem` scheduled on a global queue calls `terminate()` at the
timeout and the result then throws `EngineError("<tool> timed out")`.

**Video rules** (`mov`, `mp4`, `m4v`):
1. `AVURLAsset(url:)`; `try await asset.loadTracks(withMediaType: .video)`; none → `BatchSkip(.unsupported)`.
2. Codec from `try await track.load(.formatDescriptions)` +
   `CMFormatDescriptionGetMediaSubType`: HEVC (`kCMVideoCodecType_HEVC`,
   `kCMVideoCodecType_HEVCWithAlpha`) → `BatchSkip(.alreadyEfficient)`;
   ProRes family (`kCMVideoCodecType_AppleProRes*`) → `BatchSkip(.editingFormat)`.
3. Preset: `.nearLossless` → `AVAssetExportPresetHEVCHighestQuality`;
   `.smaller` → `AVAssetExportPresetHEVC1920x1080`. Session nil or
   `AVAssetExportSession.compatibility` says no → `BatchSkip(.unsupported)`.
4. File type: `mov` → `.mov`, `mp4` → `.mp4`, `m4v` → `.m4v`.
   `session.metadata = try await asset.load(.metadata)`;
   `shouldOptimizeForNetworkUse = true` for mp4/m4v.
5. `try await session.export(to: output, as: fileType)` (macOS 15 async API).
6. Verify: output duration within 0.1 s of the input, else delete and throw `EngineError`.
7. `estimate`: build the same session and
   `try await session.estimatedOutputFileLengthInBytes` (if that name does not
   compile on this SDK, use `try await BatchEstimate.byRunning(self, …)`).

**Audio rules**: `wav`, `wave`, `aif`, `aiff` only, and only when
`options.allowFormatChange` (else `BatchSkip(.needsFormatChange)`). Everything
else in `.audio` → `BatchSkip(.alreadyEfficient)`. Convert with `AVAudioFile`:
read `forReading: input`, write `forWriting: output` with settings
`[AVFormatIDKey: kAudioFormatAppleLossless, AVSampleRateKey: rate,
AVNumberOfChannelsKey: channels, AVEncoderBitDepthHintKey: bitDepth]`
(bitDepth from `fileFormat.settings[AVLinearPCMBitDepthKey]`, default 16),
`commonFormat: processingFormat.commonFormat, interleaved:
processingFormat.isInterleaved`; copy in 32 768-frame buffers; call
`close()` on both files. Verify the output `length` equals the input's.

**Archive rules** (zip, docx, xlsx, pptx, odt, ods, odp, epub):
1. List: `unzip -Z1 input` → entry names. Any name starting `/`, containing
   `..` as a component, or containing `\` → `BatchSkip(.unsupported)`. Empty → `.unsupported`.
2. Encryption: `unzip -Z -v input`; regex `file security status:\s+encrypted`
   matches → `BatchSkip(.encrypted)`.
3. Extract into a fresh temp folder: `unzip -qq -o -P ultramac-no-password input -d <tmp>`.
   Non-zero exit → `BatchSkip(.encrypted)` if stderr mentions `password`,
   else `EngineError`.
4. Walk `<tmp>`: any symlink, or any path whose `CleanerPath.canonical` is not
   inside `<tmp>` → `BatchSkip(.unsupported)`.
5. If `imageOptimiser` is set and `options.categories.contains(.image)`:
   for each extracted file with extension png/jpg/jpeg, run it into a temp
   file; replace the extracted file only when the result is smaller. Ignore
   `BatchSkip` and errors per image.
6. Repack in original entry order (file entries only, skip names ending `/`):
   if `mimetype` exists: `zip -X -0 -q output mimetype` (stored, first).
   Then `zip -X -9 -q -D -nw output -@` from `<tmp>` with the remaining
   names on stdin, one per line, in the order of step 1.
7. Verify: `unzip -tqq output` exit 0, and `unzip -Z1 output` file names
   equal the original file names (same set; `mimetype` first if present).
   Else throw `EngineError("Repacked archive did not verify")`.
8. Always delete `<tmp>`.

**Tests**
- Media: write a 1-second 320×240 H.264 `.mov` with `AVAssetWriter` (30
  solid frames from `CVPixelBufferCreate`); `optimise` produces a playable
  file whose video track is HEVC and duration within 0.1 s; running it again
  on the output throws `BatchSkip(.alreadyEfficient)`. Write a 1-second
  16-bit 44.1 kHz WAV with `AVAudioFile`; without `allowFormatChange`
  → `.needsFormatChange`; with it → `.m4a` output, `AVAudioFile(forReading:)`
  length equals 44 100 frames, `outputExtension` returns `m4a`.
- Archive: build a folder with `[Content_Types].xml`, `word/document.xml`
  (20 KB of repeated XML text) and `word/media/image1.png`; zip it **stored**
  (`zip -X -0 -r`) as `doc.docx`; `optimise` gives a smaller file, the same
  entry set, `[Content_Types].xml` still first, `unzip -tqq` passes. EPUB:
  `mimetype` stored first stays first and stored (check `unzip -Z -v`
  output for the first entry shows `compression method: none`). An entry
  named `../evil.txt` (build with `zip` from a nested working folder) →
  `.unsupported`. An encrypted zip (`zip -P secret`) → `.encrypted`.
  Inputs byte-identical afterwards.

**Acceptance**: suites pass in under 30 s; no temp folders left (check
`FileManager.default.temporaryDirectory` for names starting `ultramac-` you
created, by remembering their paths).

---

### WP4 Batch runner and batch UI — budget 650 — needs WP1

**Creates**
- `Sources/UltraMacCore/Optimiser/Batch/BatchRunner.swift`
- `Sources/UltraMacCore/Optimiser/UI/OptimiserBatchModel.swift`
- `Sources/UltraMacCore/Optimiser/UI/OptimiserBatchView.swift`
- `Tests/UltraMacCoreTests/BatchRunnerTests.swift`

**API**
```swift
public struct BatchRunReport: Hashable, Sendable {
    public let results: [BatchItemResult]
    public let summary: BatchSummary
    /// nil when backups were off or nothing was replaced.
    public let backupManifest: URL?
}

public struct BatchRunner: Sendable {
    public init(optimisers: [any FileOptimiser], backupRoot: URL = BatchBackup.defaultRoot)
    public func scan(folder: URL, options: BatchOptions) throws -> (files: [BatchFile], skipped: [BatchItemResult])
    /// Dry run. Nothing on disk changes.
    public func estimate(_ files: [BatchFile], options: BatchOptions,
                         progress: @escaping @Sendable (BatchProgress) -> Void) async -> [BatchItemResult]
    public func run(_ files: [BatchFile], options: BatchOptions,
                    progress: @escaping @Sendable (BatchProgress) -> Void) async -> BatchRunReport
}

public extension BatchItemResult {
    /// A ledger line for a replaced file, so the Savings dashboard counts it. nil otherwise.
    func savingsRecord(folderPath: String, quality: Quality) -> SavingsRecord?
}

@MainActor @Observable
public final class OptimiserBatchModel {
    public enum Stage: Equatable { case choosing, scanning, ready, estimating, running, finished }
    public var folder: URL?
    public var options: BatchOptions
    public private(set) var stage: Stage
    public private(set) var files: [BatchFile]
    public private(set) var results: [BatchItemResult]     // scan skips + estimate or run results
    public private(set) var progress: BatchProgress?
    public private(set) var summary: BatchSummary
    public private(set) var lastManifest: URL?
    public private(set) var errorMessage: String?
    public init(runner: BatchRunner, onRecords: @escaping @MainActor ([SavingsRecord]) -> Void = { _ in })
    public func choose(_ folder: URL)      // stores folder, then scan()
    public func scan()
    public func estimate()
    public func run()
    public func cancel()
    public func restoreLastRun() -> (restored: Int, skipped: [String])
}
```

**Runner rules**
- Optimiser for a file: first in `optimisers` with `isAvailable` and
  `categories.contains(file.category)`.
- Per file in `run`: `before = BatchFileSignature(url:)` (nil →
  `.skipped(.changedDuringRun)`); output = same folder,
  `.ultramac-batch-<UUID>.<outputExtension>`; `try await optimise`;
  `BatchSkip` → `.skipped(reason)`; other error → `.failed(message)`; on
  any non-success make sure the output is deleted; on success
  `BatchReplacer(backup:).commit`. One `BatchBackup` per run (only when
  `options.backup == .backupFolder`).
- Per file in `estimate`: `try await optimiser.estimate`; worth replacing →
  `.estimated(bytesAfter:)`, else `.skipped(.notSmaller)`.
- Concurrency: `.video` and `.audio` files run one at a time in one lane;
  all others in a `withTaskGroup` lane limited to
  `max(1, min(4, ProcessInfo.processInfo.activeProcessorCount / 2))`
  concurrent files. Both lanes run at once.
- Cancellation: before each file check `Task.isCancelled`; unstarted files
  become `.skipped(.cancelled)`.
- Progress: call `progress` at most every 100 ms and once at the end
  (keep the last-sent time in a small lock-protected box, `OSAllocatedUnfairLock`).
- Results keep the input order of `files`.
- `savingsRecord`: only `.replaced`; `fileName` = last path component,
  `automationName` = `"Folder batch"`, `steps` = `[.optimise(quality)]`,
  `inputKind`/`outputKind` = `ImageKind(pathExtension:)` of the original
  and final names (`.other` for non-images), `engineID` = `optimiserID`,
  `outcome` = `.replaced`, `durationSeconds` = the result's.

**UI** (`OptimiserBatchView.swift`, two views):
- `struct OptimiserBatchSection: View` — `init(model: OptimiserBatchModel)`.
  A Form `Section("Optimise a Folder")` with one line of text ("Shrinks
  images, PDFs, videos and documents in a folder you choose. Nothing changes
  until you confirm."), a `Button("Optimise a Folder…")` that shows the sheet
  (`@State var isPresented`), and when `lastManifest != nil` a `LabeledContent`
  "Last run" with the saved bytes and a "Restore Originals…" button (asks with
  `Confirm.destructive("Restore the originals?", "Files changed since then are kept as they are.", action: "Restore")`).
- `struct OptimiserBatchSheet: View` — about 640×560, `Form` with
  `.formStyle(.grouped)`:
  1. Folder row: abbreviated path + "Choose…" (`NSOpenPanel`, directories only, prompt "Choose").
  2. Options: a `Toggle` per `FileCategory` except `.other` (label = `title`);
     `Picker("Quality")` with "Near lossless" / "Smaller"; toggles "Remove
     image metadata", "Allow format changes (WAV and AIFF to Apple Lossless)",
     "Keep originals in a backup folder" (footer: "Backups use as much space
     as the originals until you delete them.").
  3. Summary figures row (Saved, Changed, Skipped, Failed) like
     `OptimiserSettingsView.figure`.
  4. `Table(results)` with columns File (relative path, middle-truncated),
     Type (category title), Before, After, Saved, Status
     (`BatchSkipReason.message` or "Replaced"/"Estimated"/failure text);
     sorted by saved bytes descending by default.
  5. Bottom bar: progress (`ProgressView(value:total:)` + current file +
     "Cancel") while working; otherwise "Estimate" (dry run) and
     "Optimise N Files…". The latter confirms: with backups, a normal alert
     "Optimise N files in <folder>?" / "Originals are kept in the backup
     folder."; without backups `Confirm.destructive(…, "Originals are not
     kept. Files are replaced only when the result is smaller.", action: "Optimise")`.
  6. "Done" closes. Escape cancels a running job first.

**Tests** (`BatchRunnerTests`, fake optimisers declared in the test file:
one that writes half the input's bytes, one that writes a larger file, one
that throws `BatchSkip(.alreadyEfficient)`, one that throws an error, one
that sleeps 50 ms per file):
- run replaces only the halving files; larger → `.notSmaller` and original
  intact; error → `.failed`, no `.ultramac-batch-` files left in the folder.
- estimate changes nothing on disk (compare every file's bytes and dates).
- backup on → manifest exists with one entry per replaced file; backup off
  → `backupManifest == nil`.
- cancellation: cancel the task after start with the sleeping optimiser
  over 20 files → some `.skipped(.cancelled)`, no temp files left.
- progress is called with `done == total` at the end.
- `savingsRecord` maps fields as specified.

**Acceptance**: suite passes; the sheet builds (no UI tests). Uses only
WP0/WP1 types plus existing Optimiser types.

---

### WP5 Deletion safety (the only deleter) — budget 520 — needs WP0

**Creates**
- `Sources/UltraMacCore/Cleaner/Safety/CleanerPathPolicy.swift`
- `Sources/UltraMacCore/Cleaner/Safety/DeletionEngine.swift`
- `Sources/UltraMacCore/Cleaner/Safety/Trashers.swift`
- `Sources/UltraMacCore/Cleaner/Safety/OperationLog.swift`
- `Tests/UltraMacCoreTests/CleanerPathPolicyTests.swift`
- `Tests/UltraMacCoreTests/DeletionEngineTests.swift`

**API**
```swift
public struct CleanerPathPolicy: Sendable {
    public let home: URL
    public let appRoots: [URL]
    public let scanRoots: [URL]        // large and old files
    public let duplicateRoots: [URL]   // duplicates and similar images
    public let ignored: [URL]
    /// Every root is canonicalised with `CleanerPath.realPath` when it exists.
    public init(home: URL, appRoots: [URL], scanRoots: [URL], duplicateRoots: [URL], ignored: [URL])
    /// appRoots = [/Applications, home/Applications]; scanRoots = [home].
    public static func standard(home: URL, ignored: [URL], duplicateRoots: [URL]) -> CleanerPathPolicy
    public func allowedRoots(for source: CleanableSource) -> [URL]
    /// nil when `url` may be removed as `source`; otherwise why not.
    public func check(_ url: URL, source: CleanableSource) -> DeletionSkipReason?
    /// True when the item is visible but must never be selectable (for the space map).
    public func isProtected(_ url: URL) -> Bool
}

public struct SystemTrasher: Trashing { public init() }          // FileManager.trashItem(at:resultingItemURL:)
public struct FolderTrasher: Trashing {                           // tests only: moves into `folder`, unique names
    public let folder: URL
    public init(folder: URL)
}
public struct WorkspaceRunningApps: RunningAppChecking { public init() }   // NSRunningApplication.runningApplications(withBundleIdentifier:)

public struct OperationLog: Sendable {
    public static var defaultURL: URL   // ~/Library/Logs/FunMac/cleaner-operations.log
    public let url: URL
    public init(url: URL = OperationLog.defaultURL)
    /// Appends one line: ISO-8601 date, TAB, action, TAB, bytes, TAB, path. Creates the file and folder.
    public func append(action: String, bytes: Int64, path: String)
}

public struct DeletionEngine: Sendable {
    public init(policy: CleanerPathPolicy, trasher: any Trashing, running: any RunningAppChecking, log: OperationLog?)
    public func delete(_ items: [CleanableItem], mode: DeletionMode, dryRun: Bool) -> DeletionReport
    public func undo(_ report: DeletionReport) -> (restored: [DeletionRecord], failed: [DeletionSkip])
}
```

**`allowedRoots(for:)`**: `.junk(c)` → `c.relativeRoots` under home;
`.largeFile`, `.oldFile` → `scanRoots`; `.duplicate`, `.similarImage` →
`duplicateRoots`; `.appBundle` → `appRoots`; `.appLeftover`, `.orphan` →
`LeftoverLocations.relativeRoots` under home.

**`check(_:source:)`, in this order** (first failure wins):
1. `CleanerPath.canonical(url)` nil → `.notCanonical`; its path differs from
   `url.path` → `.symlinkInPath`.
2. Inside a system prefix → `.protectedPath`: `/System`, `/usr`, `/bin`,
   `/sbin`, `/Library`, `/private/etc`, `/private/var/db`, `/cores`,
   `/Applications/Utilities`.
3. `isProtected(url)` → `.protectedPath`. Protected = same as or inside any of
   (under home) `Library/Application Support/FunMac`, `Library/Logs/FunMac`,
   `Library/Mobile Documents`, `Library/CloudStorage`, `Library/Keychains`,
   `Library/Mail`, `Library/Messages`, `Library/Photos`; or any path
   component ending `.photoslibrary`, `.musiclibrary`, `.tvlibrary`,
   `.fcpbundle`, `.logicx`; or exactly equal to home, `home/Library`, or any
   allowed root of any source. For `.largeFile`, `.oldFile`, `.duplicate`,
   `.similarImage` also anything inside `home/Library`.
4. Same as or inside an `ignored` path → `.ignoredByUser`.
5. Not strictly inside one of `allowedRoots(for: source)` →
   `.outsideAllowedRoots`. Depth rule: `.junk`, `.appLeftover`, `.orphan`
   must be depth 1 (direct child); `.appBundle` depth 1 or 2 with extension
   `app`.
6. `.appBundle(id)` with `id.hasPrefix("com.apple.")` → `.appleApp`.

**`delete` steps** (per call):
1. Drop items that are inside another item in the same request (the parent
   covers them); they are not reported.
2. Duplicate guard: group items by `duplicate`/`similarImage` group id; if
   the request contains `copies` items of a group, every item of that group
   is skipped `.lastCopy`.
3. For each remaining item, in order:
   a. `policy.check(item.url, source: item.source)` → skip with that reason.
   b. `ItemSnapshot.capture(item.url)` nil → `.missing`; `!item.snapshot.matches(now)` → `.changedSinceScan`.
   c. `item.ownerBundleID` (or the bundle id of `.appBundle`/`.appLeftover`) running → `.ownerRunning`.
   d. Mode rules: item is `.junk(.trash)` and `mode == .trash` → `.alreadyInTrash`;
      `mode == .permanent` and the item is not `.junk(.trash)` → `.permanentNotAllowed`.
   e. `dryRun` → record as removed with `trashedPath: nil`, log `DRYRUN`.
   f. `.trash`: `trasher.trash(url)` → record with the trashed path, log `TRASH`.
      `.permanent`: `FileManager.default.removeItem`, log `DELETE`.
      `CocoaError` with code `fileWriteNoPermission` / `.fileWriteVolumeReadOnly`
      or POSIX `EACCES`/`EPERM` → `.noPermission`; other errors → `.failed`
      with the error text. Log `SKIP` lines for skips.
4. Never call anything else that removes files. No recursion of our own.

**`undo`**: for each record with `trashedPath`: original path exists →
failed `.failed` "Something new is at the original place"; the original's
parent missing → recreate it only if `policy` allows the original path for
some source (use `.largeFile` check on the parent, else skip); then
`FileManager.default.moveItem(trashed → original)`; log `UNDO`.

**Tests** (fake home = `TempTree`; `FolderTrasher` into a sibling `trash`
folder; a fake `RunningAppChecking` with a settable set; log in the tree):
- policy: cache child allowed for `.junk(.userCaches)`; `Library/Caches`
  itself → `.protectedPath`; grandchild of `Library/Caches` →
  `.outsideAllowedRoots`; `Library/Application Support/FunMac/x` →
  `.protectedPath`; `Pictures/My.photoslibrary/x` for `.largeFile` →
  `.protectedPath`; `Library/x` for `.largeFile` → `.protectedPath`;
  ignored folder child → `.ignoredByUser`; `/System/Library/x` →
  `.protectedPath`; path through a symlinked folder → `.symlinkInPath`;
  `.appBundle("com.apple.Safari")` → `.appleApp`; app at depth 3 →
  `.outsideAllowedRoots`.
- engine: trashes an allowed cache folder and records where it went; dry run
  removes nothing and reports the bytes; snapshot mismatch after rewriting a
  file → `.changedSinceScan`; replacing an ancestor with a symlink after the
  scan → `.symlinkInPath` and the target folder's contents untouched;
  running owner → `.ownerRunning`; `.permanent` on a cache item →
  `.permanentNotAllowed`; trash-category item with `.trash` →
  `.alreadyInTrash`, with `.permanent` → removed; a request with both copies
  of a 2-copy duplicate group → both `.lastCopy`; parent and child both
  requested → one record; `undo` puts the item back byte-identical; undo when
  the original place is taken → failed; log file has one line per action.

**Acceptance**: suites pass; `grep -rn "removeItem\|trashItem" Sources/UltraMacCore/Cleaner`
shows hits only in `DeletionEngine.swift` and `Trashers.swift`.

---

### WP6 Junk and large/old scanners — budget 420 — needs WP0

**Creates**
- `Sources/UltraMacCore/Cleaner/Scan/JunkScanner.swift`
- `Sources/UltraMacCore/Cleaner/Scan/LargeOldFinder.swift`
- `Tests/UltraMacCoreTests/JunkScannerTests.swift`
- `Tests/UltraMacCoreTests/LargeOldFinderTests.swift`

**API**
```swift
public struct JunkScanResult: Sendable {
    public var items: [JunkCategory: [CleanableItem]]   // largest first within each category
    /// Categories whose root exists but could not be read (usually: Full Disk Access is off).
    public var unreadable: Set<JunkCategory>
}

public struct JunkScanner: Sendable {
    public init(home: URL, now: Date = Date())
    public func scan(categories: Set<JunkCategory>, sizer: DirectorySizer,
                     progress: @escaping @Sendable (JunkCategory) -> Void = { _ in }) async -> JunkScanResult
}

public struct LargeOldOptions: Sendable, Hashable {
    public var roots: [URL]
    public var minLargeBytes: Int64 = 100 * 1024 * 1024
    public var oldAfterDays: Int = 365
    public var minOldBytes: Int64 = 10 * 1024 * 1024
    public var excluded: [URL] = []      // e.g. ~/Library; skipped entirely
    public init(roots: [URL], minLargeBytes: Int64 = 100 * 1024 * 1024, oldAfterDays: Int = 365,
                minOldBytes: Int64 = 10 * 1024 * 1024, excluded: [URL] = [])
}

public struct LargeOldFinder: Sendable {
    public init(now: Date = Date())
    public func find(_ options: LargeOldOptions, sizer: DirectorySizer,
                     progress: @escaping @Sendable (Int) -> Void = { _ in }) async -> [CleanableItem]
}
```

**Junk rules** (each item = `CleanableItem.make(url:source: .junk(c), risk: c.risk, sizer:, ownerBundleID:, note:)`):
- `userCaches`: direct children of `Library/Caches`, excluding names that
  start with `.` or `com.apple.`, and the names `CloudKit`, `FamilyCircle`,
  `Homebrew`, `pip`, `Yarn`, `CocoaPods`. `ownerBundleID` = the name when it
  has at least two dots and only `[A-Za-z0-9.-]`.
- `userLogs`: direct children of `Library/Logs`, excluding `FunMac` and names starting `.`.
- `xcodeDerivedData`, `xcodeDeviceSupport`, `xcodeArchives`,
  `simulatorCaches`, `homebrewCache`, `trash`, `mailDownloads`,
  `iosBackups`: every direct child of each root in `relativeRoots`
  (skip `.DS_Store`; for `trash` include dot-files except `.DS_Store`).
  `ownerBundleID` = `category.ownerBundleID`.
- `npmCache`: `.npm/_cacache` as one item. `pipCache`: `Library/Caches/pip`.
  `yarnCache`: `Library/Caches/Yarn`. `cocoaPodsCache`:
  `Library/Caches/CocoaPods`. `gradleCache`: `.gradle/caches` (note "Stop
  Gradle first."). Each only when it exists.
- `oldInstallers`: direct children of `Downloads` with extension `dmg`, `pkg`,
  `mpkg`, `xip`, `iso` whose modification date is older than 30 days.
- `partialDownloads`: direct children of `Downloads` with extension
  `download`, `crdownload`, `part`, `partial` older than 7 days.
- Items of 0 allocated bytes are left out. A root that exists but whose
  listing throws → add the category to `unreadable`.
- Call `progress(category)` before each category. Stop early when
  `Task.isCancelled`.

**Large/old rules**: enumerate each root with
`[.skipsHiddenFiles, .skipsPackageDescendants]`; skip packages themselves
(`isPackageKey`), anything inside `excluded`, symlinks, dataless files
(`st_flags & 0x40000000`). For each regular file: allocated from `lstat`
blocks; `lastUsed = max(contentAccessDate, contentModificationDate)`.
`allocated >= minLargeBytes` → `.largeFile` (note "Not opened since <date>"
when also old); else old (`lastUsed` older than `oldAfterDays`) and
`allocated >= minOldBytes` → `.oldFile`. Risk `.caution` for both. Sort by
size descending. Report `progress(filesSeen)` every 500 files.

**Tests**: fake home with `Library/Caches/com.example.app/blob` (50 KB),
`Library/Caches/com.apple.Safari/x`, `Library/Caches/pip/x`,
`Library/Logs/FunMac/x`, `Library/Logs/App/x`, `.npm/_cacache/x`,
`Downloads/old.dmg` (mtime 60 days ago), `Downloads/new.dmg` (now),
`Downloads/stuck.crdownload` (10 days ago), `.Trash/thing`. Expect each
category's names exactly (Apple cache, FunMac log and new.dmg absent;
`pip` only under `pipCache`); `ownerBundleID == "com.example.app"`; a
category not requested is absent; an unreadable root (`chmod 000` a
`Library/Logs` copy, restore permissions in `defer`) lands in `unreadable`.
Large/old: a 2 MB file found with `minLargeBytes: 1 MB`; a 1.5 MB file with
mtime/atime 2 years ago found as `.oldFile` with `minOldBytes: 1 MB`; files
under an `excluded` folder and inside `X.app/Contents` absent.

**Acceptance**: suites pass; no path outside the fake home is read (all
roots derive from `home`).

---

### WP7 Duplicates and similar images — budget 450 — needs WP0

**Creates**
- `Sources/UltraMacCore/Cleaner/Scan/DuplicateFinder.swift`
- `Sources/UltraMacCore/Cleaner/Scan/CloneInfo.swift`
- `Sources/UltraMacCore/Cleaner/Scan/SimilarImageFinder.swift`
- `Tests/UltraMacCoreTests/DuplicateFinderTests.swift`
- `Tests/UltraMacCoreTests/SimilarImageFinderTests.swift`

**API**
```swift
public struct CloneInfo: Hashable, Sendable {
    public let cloneID: UInt64
    /// True when APFS says the file may share blocks with a clone.
    public let mayShareBlocks: Bool
    /// Bytes only this file owns (not shared with clones).
    public let privateSize: Int64
    /// nil when the volume or OS does not report it.
    public static func read(_ url: URL) -> CloneInfo?
}

public struct DuplicateGroup: Identifiable, Hashable, Sendable {
    public let id: String               // full SHA-256 hex
    public let fileBytes: Int64         // logical size of one copy
    public var items: [CleanableItem]   // oldest first; source .duplicate(groupID: id, copies: items.count)
    /// Item ids that share storage with another item in the group (APFS clones).
    public var clonedItemIDs: Set<UUID>
    /// Bytes freed by keeping one copy: allocated size of every item except the first,
    /// counting each distinct clone id once.
    public var reclaimableBytes: Int64
}

public struct DuplicateFinder: Sendable {
    public init(minBytes: Int64 = 100 * 1024, chunk: Int = 64 * 1024)
    public func find(in roots: [URL], excluded: [URL] = [], sizer: DirectorySizer,
                     progress: @escaping @Sendable (String) -> Void = { _ in }) async throws -> [DuplicateGroup]
    /// SHA-256 of the first and last `chunk` bytes (whole file when smaller than 2 × chunk).
    static func partialHash(_ url: URL, chunk: Int) throws -> String
    /// SHA-256 of the whole file, streamed in 1 MB reads.
    static func fullHash(_ url: URL) throws -> String
}

public struct SimilarGroup: Identifiable, Hashable, Sendable {
    public let id: String
    public var items: [CleanableItem]   // source .similarImage(groupID: id, copies: items.count)
}

public struct SimilarImageFinder: Sendable {
    public init(threshold: Float = 0.35, maxImages: Int = 2000, minBytes: Int64 = 50 * 1024)
    public func find(in roots: [URL], excludingPaths: Set<String> = [], sizer: DirectorySizer,
                     progress: @escaping @Sendable (Int) -> Void = { _ in }) async throws -> [SimilarGroup]
    /// Vision feature-print distance between two images.
    static func distance(_ a: URL, _ b: URL) throws -> Float
}
```

**Duplicate rules**: enumerate roots with
`[.skipsHiddenFiles, .skipsPackageDescendants]`; skip packages, symlinks,
dataless files, files below `minBytes`, anything under `excluded`. Dedupe
inodes first: files with the same `(st_dev, st_ino)` are one file (hard
links are **not** duplicates; keep the first path). Group by size; groups of
1 dropped. Then by `partialHash`; then by `fullHash`. Groups of ≥ 2 become a
`DuplicateGroup`; items are made with `CleanableItem.make` (risk `.caution`,
note "Same contents as N other files"), ordered by modification date
ascending. `clonedItemIDs`: items whose `CloneInfo.cloneID` equals another
item's and `mayShareBlocks`. Throw `CancellationError` when cancelled.
Sort groups by `reclaimableBytes` descending. **Nothing is ever selected
here.**

**CloneInfo**: `getattrlist` with `FSOPT_NOFOLLOW | FSOPT_ATTR_CMN_EXTENDED`
and `attrlist.forkattr = ATTR_CMNEXT_PRIVATESIZE | ATTR_CMNEXT_CLONEID | ATTR_CMNEXT_EXT_FLAGS`
(values `0x8`, `0x100`, `0x200`; declare them as local `UInt32` constants if
Darwin does not import them), `bitmapcount = ATTR_BIT_MAP_COUNT`. The buffer
is: `UInt32` length, then `off_t` private size, `UInt64` clone id,
`UInt64` ext flags, packed in that order with no padding; read with
`loadUnaligned(fromByteOffset:as:)`. `mayShareBlocks = flags & 0x1 != 0`
(`EF_MAY_SHARE_BLOCKS`). Any failure → nil.

**Similar rules**: images (`ImageKind != .other`, not animated) under the
roots, same skips as duplicates, not in `excludingPaths`, at most
`maxImages` (largest first). `VNGenerateImageFeaturePrintRequest` per image
with `VNImageRequestHandler(url:)`; pairwise
`computeDistance`; union-find of pairs below `threshold`; groups ≥ 2; items
`.caution`, note "Looks like N other images".

**Tests**: three 200 KB random files where two are byte-identical copies
and the third differs only in its last byte → exactly one group of 2
(partial hash must include the tail); a hard link to one copy does not add
a third member; a `clonefile()` copy (Darwin `clonefile(src, dst, 0)`; if it
fails, the volume is not APFS: skip the clone assertions) is in the group
and in `clonedItemIDs`, and `reclaimableBytes` is less than
`2 × allocated`; files inside `X.app/` ignored; `minBytes` respected;
`partialHash` equal for two files that differ only in the middle. Similar:
draw a gradient image A, write A' as a 90 %-scaled JPEG at quality 0.5, and
a noise image B; assert `distance(A, A') < distance(A, B)`; then
`find` with `threshold = (dAA' + dAB) / 2` groups A and A' only.

**Acceptance**: suites pass; finders never write or delete anything.

---

### WP8 Apps, leftovers and the uninstall planner — budget 520 — needs WP0

**Creates**
- `Sources/UltraMacCore/Cleaner/Apps/AppInventory.swift`
- `Sources/UltraMacCore/Cleaner/Apps/LeftoverMatcher.swift`
- `Sources/UltraMacCore/Cleaner/Apps/LeftoverScanner.swift`
- `Sources/UltraMacCore/Cleaner/Apps/UninstallPlanner.swift`
- `Tests/UltraMacCoreTests/LeftoverMatcherTests.swift`
- `Tests/UltraMacCoreTests/AppUninstallTests.swift`

**API**
```swift
public struct InstalledApp: Identifiable, Hashable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let bundleID: String
    public let name: String
    public let version: String
    public let bytes: Int64
    public let lastUsed: Date?
    public let isAppleApp: Bool        // bundle id starts "com.apple."
    public let isAppStoreApp: Bool     // Contents/_MASReceipt/receipt exists
    public let isRemovable: Bool       // FileManager.isDeletableFile(atPath:)
}

public struct AppInventory: Sendable {
    public init(roots: [URL])
    public static func standardRoots(home: URL) -> [URL]   // [/Applications, home/Applications]
    /// `.app` bundles directly in each root and one folder deeper. Sorted by name.
    public func apps(sizer: DirectorySizer) async -> [InstalledApp]
}

public enum LeftoverMatcher {
    /// File name without `.plist`, `.savedState`, `.binarycookies`, and without the
    /// `.<UUID>` part of ByHost names (`com.x.y.<UUID>.plist` -> `com.x.y`).
    public static func stem(of fileName: String) -> String
    /// Reverse-DNS with ≥ 3 components of `[A-Za-z0-9-]`, e.g. `com.example.App`.
    public static func looksLikeBundleID(_ text: String) -> Bool
    /// The tier that matched, or nil.
    public static func match(fileName: String, bundleID: String, appName: String, tier: MatchTier) -> MatchTier?
}

public struct LeftoverScanner: Sendable {
    public init(home: URL)
    public func leftovers(bundleID: String, appName: String, tier: MatchTier, sizer: DirectorySizer) async -> [CleanableItem]
    /// Items in Containers, Group Containers, Saved Application State, Preferences, HTTPStorages,
    /// WebKit and Application Scripts that look like an app's but match no known bundle id.
    public func orphans(knownBundleIDs: Set<String>, sizer: DirectorySizer) async -> [CleanableItem]
}

public struct UninstallPlan: Hashable, Sendable {
    public let app: InstalledApp
    /// App bundle first, then leftovers largest first.
    public let items: [CleanableItem]
    /// Ids preselected: the bundle and strict matches. Enhanced matches are not.
    public let preselected: Set<UUID>
    /// Why this app cannot be uninstalled here, or nil.
    public let blockedReason: String?
}

public struct UninstallPlanner: Sendable {
    public init(home: URL)
    public func plan(for app: InstalledApp, tier: MatchTier, sizer: DirectorySizer) async -> UninstallPlan
}
```

**Matcher rules** (all comparisons case-insensitive; `bundleID` with prefix
`com.apple.` or shorter than 5 characters never matches):
- strict: `stem == id`; or `stem.hasPrefix(id + ".")`; or stem is a team
  prefix (10 uppercase letters/digits) + `.` + rest, and rest `== id` or
  `rest.hasPrefix(id + ".")` or `id.hasSuffix("." + rest)` when `rest` has
  ≥ 2 components (group containers such as `ABCDE12345.com.example`).
- enhanced (only when `tier == .enhanced`, after strict fails): normalised
  stem (lowercased, spaces/`-`/`_` removed) equals normalised `appName`,
  the normalised name is ≥ 5 characters, and not in
  `["google", "microsoft", "apple", "adobe", "mozilla", "helper", "update",
  "updater", "settings", "support", "library", "system", "service",
  "services", "agent", "daemon", "launcher", "installer", "uninstaller",
  "plugin", "plugins"]`.

**Leftover scanning**: for each root in `LeftoverLocations.relativeRoots`
(under home), each direct child; `LaunchAgents` children also match when the
plist's `Label` matches strictly. Item: source `.appLeftover(bundleID:)`,
`ownerBundleID = bundleID`, risk `.safe` for strict, `.caution` for
enhanced (note "Matched by name, not by bundle id"). Unreadable roots are
skipped silently. Do not return the same path twice.

**Orphans**: in the roots listed in the API comment, stems where
`looksLikeBundleID`, not `com.apple.`, no strict match against any
`knownBundleIDs` entry (also not a prefix of one, e.g. `com.x.app` vs known
`com.x.app.helper`), and for Group Containers only when the rest after the
team prefix looks like a bundle id. Risk `.caution`, source `.orphan`,
note "No installed app uses this.".

**Planner**: `blockedReason` = "Apple apps are part of macOS." when
`isAppleApp`; "Ultra Mac cannot remove this app. Drag it to the Trash in
Finder." when `!isRemovable`. Bundle item: source `.appBundle(bundleID:)`,
risk `.safe`, `ownerBundleID = bundleID`. Leftovers from `LeftoverScanner`
with `tier`.

**Tests**: matcher table — `com.example.App` matches `com.example.App.plist`,
`com.example.App.savedState`, `com.example.App.helper`,
`ABCDE12345.com.example.App`, ByHost `com.example.App.0A1B2C3D-…-.plist`;
does **not** match `com.example.Application`, `com.evil.exampleapp`,
`com.example`, `com.apple.Safari` (for id `com.apple.Safari`); enhanced
matches folder `Example App` for app name "Example App" but not `Google`
for "Google". Inventory: fake `/Applications` root (a `TempTree` folder) with
`Example.app` (minimal `Contents/Info.plist` with `CFBundleIdentifier`,
`CFBundleName`, `CFBundleShortVersionString`), `Vendor/Tool.app` (depth 2)
and `Deep/A/B.app` (depth 3, excluded). Leftovers in a fake home for
`com.example.App`: Application Support folder, cache, container,
preferences plist, saved state, LaunchAgent plist whose file name differs
but `Label` is `com.example.App.agent` → all found, strict; an unrelated
`com.other.Thing` container appears in `orphans` when known ids are
`["com.example.App"]`, and not when `com.other.Thing` is known. Planner:
`com.apple.Safari` app → blocked; normal app → bundle first and in
`preselected`; enhanced-only leftover not preselected.

**Acceptance**: suites pass; nothing is deleted (pure discovery).

---

### WP9 System visibility and the space map model — budget 560 — needs WP0

**Creates**
- `Sources/UltraMacCore/Cleaner/System/StartupItems.swift`
- `Sources/UltraMacCore/Cleaner/System/MemoryStatus.swift`
- `Sources/UltraMacCore/Cleaner/Space/SpaceScanner.swift`
- `Sources/UltraMacCore/Cleaner/Space/VolumeSpace.swift`
- `Sources/UltraMacCore/Cleaner/Space/TreemapLayout.swift`
- `Tests/UltraMacCoreTests/CleanerSystemTests.swift`
- `Tests/UltraMacCoreTests/SpaceMapTests.swift`

**API**
```swift
public enum StartupScope: String, Codable, CaseIterable, Sendable, Hashable {
    case userAgent, allUsersAgent, systemDaemon
    public var title: String   // "Your Login Agents", "Agents for All Users", "System Daemons"
}

public struct StartupItem: Identifiable, Hashable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let label: String
    public let program: String?        // Program, or ProgramArguments[0]
    public let scope: StartupScope
    public let isDisabled: Bool        // plist "Disabled" == true
    public let runsAtLoad: Bool
    public let keepsAlive: Bool        // KeepAlive true or a dictionary
}

public enum StartupItems {
    public static func standardRoots(home: URL) -> [(URL, StartupScope)]
    // [home/Library/LaunchAgents: userAgent, /Library/LaunchAgents: allUsersAgent, /Library/LaunchDaemons: systemDaemon]
    public static func list(roots: [(URL, StartupScope)]) -> [StartupItem]   // sorted by scope then label; unreadable plists skipped
}

public enum MemoryPressure: String, Sendable, Hashable { case normal, warning, critical, unknown }

public struct MemorySnapshot: Hashable, Sendable {
    public let total: UInt64
    public let appMemory: UInt64      // internal - purgeable pages
    public let wired: UInt64
    public let compressed: UInt64
    public let cachedFiles: UInt64    // external pages
    public let swapUsed: UInt64
    public let pressure: MemoryPressure
    public var used: UInt64 { appMemory + wired + compressed }
}

public struct ProcessMemory: Identifiable, Hashable, Sendable {
    public let id: Int32              // pid
    public let name: String
    public let footprint: UInt64      // ri_phys_footprint
}

public enum MemoryStatus {
    public static func snapshot() -> MemorySnapshot?
    public static func topProcesses(limit: Int = 10) -> [ProcessMemory]
    /// 1 -> normal, 2 -> warning, 4 -> critical, else unknown.
    public static func pressure(level: Int32) -> MemoryPressure
}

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

public struct SpaceScanner: Sendable {
    public init(keepChildren: Int = 40)
    /// Builds the tree under `root`. Hard links counted once; symlinks counted as links;
    /// other volumes (different st_dev) not entered; packages sized but their children dropped.
    /// Throws CancellationError when cancelled. `progress` gets bytes counted so far, at most 10 times a second.
    public func scan(_ root: URL, progress: @escaping @Sendable (Int64) -> Void = { _ in }) async throws -> SpaceNode
}

public struct VolumeSpace: Hashable, Sendable {
    public let total: Int64
    public let available: Int64
    public let availableForImportantUsage: Int64
    public init(total: Int64, available: Int64, availableForImportantUsage: Int64)
    public var used: Int64 { total - available }
    /// Space macOS can free by itself (mostly local snapshots and caches).
    public var purgeable: Int64 { max(0, availableForImportantUsage - available) }
    /// Used space the scan of a folder did not see.
    public func elsewhere(scanned: Int64) -> Int64 { max(0, used - scanned) }
    public static func read(for url: URL) -> VolumeSpace?   // volumeTotalCapacity, volumeAvailableCapacity, volumeAvailableCapacityForImportantUsage
}

public enum TreemapLayout {
    public struct Tile: Hashable, Sendable {
        public let index: Int
        public let rect: CGRect
    }
    /// Squarified treemap (Bruls, Huizing, van Wijk). Tiles for every index with size > 0,
    /// areas proportional to size, inside `rect`, no overlaps, deterministic.
    public static func squarify(_ sizes: [Double], in rect: CGRect) -> [Tile]
}
```

**Memory implementation notes**: `host_statistics64(mach_host_self(),
HOST_VM_INFO64, …)` with `vm_statistics64_data_t`; page size from
`sysctlbyname("hw.pagesize")` (do not use the `vm_page_size` global; it is
not concurrency-safe in Swift 6). `appMemory = (internal_page_count -
purgeable_count) * page`, `wired = wire_count * page`, `compressed =
compressor_page_count * page`, `cachedFiles = external_page_count * page`.
Swap: `sysctlbyname("vm.swapusage")` into `xsw_usage`. Pressure:
`sysctlbyname("kern.memorystatus_vm_pressure_level")` (`Int32`). Processes:
`proc_listallpids`, then per pid `proc_pid_rusage(pid, RUSAGE_INFO_V4, …)`
(rebind `rusage_info_v4` to `rusage_info_t?`) for `ri_phys_footprint`, and
`proc_name`; skip pids that fail (other users' processes). **No function
here frees, purges or kills anything.**

**Treemap**: standard squarify: sort indices by size descending, lay rows
along the shorter side, add an item to the row while the worst aspect ratio
improves. Scale sizes so their sum equals `rect` area.

**Tests**: startup — fake roots with a plist `{Label: com.x.agent,
ProgramArguments: [/usr/bin/true], RunAtLoad: true}` and a broken plist →
one item, program `/usr/bin/true`, `runsAtLoad`. Memory — `snapshot()` not
nil, `total == ProcessInfo.processInfo.physicalMemory`, `used <= total`;
`pressure(level:)` mapping; `topProcesses(limit: 5)` returns ≤ 5 items,
sorted descending; `topProcesses(limit: 10_000)` includes
`ProcessInfo.processInfo.processIdentifier`. Space — tree with
`a/` (3 files), `b.bin` (1 MB), a hard link of `b.bin`, a symlink to a
large file outside: root allocated ≈ `a` + `b` (link once, symlink tiny);
children sorted desc; with `keepChildren: 2` and 5 children the third child
is an aggregate with `aggregateCount == 3`; an unreadable folder (`chmod 000`,
restored in `defer`) has `isRestricted`. Volume — `read(for: tempdir)` not
nil, `used > 0`; `purgeable`/`elsewhere` arithmetic on hand-made values.
Treemap — for sizes `[6, 6, 4, 3, 2, 2, 1]` in `600×400`: 7 tiles, each
inside the rect, areas within 1 % of proportional, pairwise intersections
< 0.5 pt², total area ≈ 240 000; zero sizes produce no tile; one size fills
the rect.

**Acceptance**: suites pass; nothing writes outside `TempTree`.

---

### WP10 CleanerService, shared components and the review sheet — budget 720 — needs WP5, WP6, WP7, WP8, WP9

The review sheet lives here (not in a UI package) so that WP11 and WP12 can
both use it while running in parallel.

**Creates**
- `Sources/UltraMacCore/Cleaner/Service/CleanerService.swift`
- `Sources/UltraMacCore/Cleaner/UI/CleanerComponents.swift`
- `Sources/UltraMacCore/Cleaner/UI/CleanerReviewSheet.swift` (spec under WP11 "Views", moved here)
- `Tests/UltraMacCoreTests/CleanerServiceTests.swift`

**API** (`CleanerService.swift`)
```swift
@MainActor @Observable
public final class CleanerService {
    public static let shared = CleanerService()

    public enum Phase: Equatable, Sendable {
        case idle
        case working(String)
        case finished(Date)
    }

    public var section: CleanerSection = .overview
    public private(set) var settings: CleanerSettings
    public private(set) var hasFullDiskAccess: Bool

    // Overview (junk)
    public private(set) var junkPhase: Phase = .idle
    public private(set) var junk: [JunkCategory: [CleanableItem]] = [:]
    public private(set) var unreadableCategories: Set<JunkCategory> = []
    /// Items the user unticked in review.
    public var excludedItemIDs: Set<UUID> = []

    // Files
    public private(set) var filesPhase: Phase = .idle
    public private(set) var largeOld: [CleanableItem] = []
    public private(set) var duplicates: [DuplicateGroup] = []
    public private(set) var similar: [SimilarGroup] = []
    /// Ticked by the user only (or by `selectAllButNewest`). Never filled by a scan.
    public var selectedFileIDs: Set<UUID> = []

    // Apps
    public private(set) var appsPhase: Phase = .idle
    public private(set) var apps: [InstalledApp] = []
    public private(set) var orphans: [CleanableItem] = []

    // Space
    public private(set) var spacePhase: Phase = .idle
    public private(set) var space: SpaceNode?
    public private(set) var volume: VolumeSpace?

    // System
    public private(set) var startupItems: [StartupItem] = []
    public private(set) var memory: MemorySnapshot?
    public private(set) var processes: [ProcessMemory] = []

    /// Newest first, at most 20, saved to `reportsURL`.
    public private(set) var reports: [DeletionReport] = []
    public private(set) var lastError: String?

    public init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        defaults: UserDefaults = .standard,
        trasher: any Trashing = SystemTrasher(),
        running: any RunningAppChecking = WorkspaceRunningApps(),
        log: OperationLog? = OperationLog(),
        reportsURL: URL = CleanerService.defaultReportsURL,
        permission: any PermissionChecking = SystemPermissionChecker(),
        appRoots: [URL]? = nil          // nil -> AppInventory.standardRoots(home:)
    )

    public static var defaultReportsURL: URL   // Application Support/FunMac/Cleaner/reports.json

    public var policy: CleanerPathPolicy { get }
    public func refreshPermission()

    // Junk
    /// Skips the scan when the last one finished under 120 s ago, unless `force`.
    public func scanJunk(force: Bool = false)
    public func cancel()
    public func items(in category: JunkCategory) -> [CleanableItem]
    public func bytes(in category: JunkCategory) -> Int64
    public func isCategorySelected(_ category: JunkCategory) -> Bool
    public func setCategory(_ category: JunkCategory, selected: Bool)   // saved in settings
    /// Selected categories except `.trash`, minus excluded items.
    public var junkReviewItems: [CleanableItem] { get }
    public var trashItems: [CleanableItem] { get }

    // Files
    public func scanFiles(force: Bool = false)
    public func selectAllButNewest(_ group: DuplicateGroup)
    public var selectedFileItems: [CleanableItem] { get }

    // Apps
    public func loadApps(force: Bool = false)        // inventory, then orphans with known = installed bundle ids ∪ running apps' bundle ids
    public func plan(for app: InstalledApp) async -> UninstallPlan

    // Space
    public func scanSpace(root: URL)                 // also reads VolumeSpace

    // System
    public func refreshSystem()                      // startup items, memory, top processes

    // Removing
    @discardableResult
    public func remove(_ items: [CleanableItem], mode: DeletionMode, dryRun: Bool) async -> DeletionReport
    @discardableResult
    public func undo(_ report: DeletionReport) async -> Int

    // Settings
    public func updateSettings(_ change: (inout CleanerSettings) -> Void)
    public func ignore(_ url: URL)
    public func unignore(_ path: String)
}
```

**Rules**
- Scans run in `Task.detached(priority: .userInitiated)` with a fresh
  `DirectorySizer`; results are assigned on the main actor. A new scan of
  the same kind cancels the previous one. `cancel()` cancels all and sets
  the phase back to `.idle` (or the previous `.finished`).
- Progress messages update the phase via `Task { @MainActor in … }`:
  "Looking at <category title>…", "Checked N files…", "Counted <bytes>…".
- Files scan: large/old with `scanRoots = [home]`, `excluded =
  [home/Library]`, thresholds from settings; duplicates in
  `settings.duplicateRoots` (empty → home/Downloads, Documents, Desktop),
  `minBytes = duplicateMinKB * 1024`; similar images (when
  `findSimilarImages`) in the same roots excluding every duplicate path.
- `remove`: builds `DeletionEngine(policy:trasher:running:log:)` and runs it
  detached; afterwards removes every `removed` id from `junk`, `largeOld`,
  `duplicates`/`similar` groups, `orphans`. A duplicate or similar group
  left with fewer than 2 items is dropped. **Every remaining item of a
  shrunk group is rebuilt with `copies` = the new count** (a new
  `CleanableItem` with the same `id` and all other fields equal), so the
  engine's last-copy guard stays correct for the next request. Also prune
  `selectedFileIDs`/`excludedItemIDs`; non-dry-run reports
  are inserted at index 0 of `reports` and saved (JSON, `.iso8601` dates).
  Dry runs change no state except returning the report.
- `undo`: runs `engine.undo` detached; removes the report from `reports`
  when everything came back; returns the restored count; sets `lastError`
  when something failed.
- `selectAllButNewest`: selects every item of the group except the one with
  the newest `snapshot.modified`.
- Settings are loaded from and saved to `defaults` under
  `CleanerSettings.key` as JSON.
- `hasFullDiskAccess` = `permission.isGranted(.fullDiskAccess)`.

**Components** (`CleanerComponents.swift`, all `internal`):
```swift
enum CleanerFormat {
    static func bytes(_ value: Int64) -> String            // ByteCountFormatter, .file, no "Zero KB"
    static func date(_ value: Date?) -> String             // relative ("3 months ago"), "Never" for nil
}
struct CleanerItemRow: View {
    init(item: CleanableItem, isOn: Binding<Bool>?, detail: String? = nil,
         onQuickLook: @escaping (URL) -> Void, onIgnore: ((URL) -> Void)? = nil)
    // checkbox (Toggle .checkbox, labels hidden) when isOn != nil; file icon
    // (NSWorkspace.shared.icon(forFile:)) 20 pt; name; CleanerPath.display(url) secondary,
    // middle-truncated; detail/note; size monospaced on the trailing edge; risk badge
    // when risk != .safe. Context menu and More menu: Reveal in Finder, Quick Look,
    // Ignore (when onIgnore). Accessibility: one combined element, label "name, size".
}
struct CleanerPhaseView: View { init(phase: CleanerService.Phase, onCancel: @escaping () -> Void) }
struct CleanerReportBanner: View { init(report: DeletionReport, onUndo: (() -> Void)?) }
    // "Moved N items (X) to the Trash." / "Removed N items (X) permanently." /
    // "Dry run: N items (X) would move to the Trash. Nothing changed."
    // + DisclosureGroup "N left alone" listing path + reason.message.
struct FullDiskAccessBanner: View { init(onOpen: @escaping () -> Void) }
    // "Cleaner sees more with Full Disk Access: the Trash, Mail downloads and app containers."
    // Steps: "Open System Settings, choose Privacy & Security > Full Disk Access, and turn on Ultra Mac."
    // Button "Open System Settings…".
```

**Tests** (`CleanerServiceTests`, `@MainActor`, serialized; fake home in a
`TempTree`; `FolderTrasher`; fake running set; fake `PermissionChecking`;
log and reports inside the tree; `appRoots: [tree/Applications]`):
- `scanJunk` then poll (`for _ in 0..<200 { if case .finished = …; try await Task.sleep(for: .milliseconds(20)) }`)
  finds a seeded cache; `junkReviewItems` excludes unselected and excluded
  items; `remove(..., .trash, dryRun: true)` changes nothing on disk;
  `remove(..., .trash, dryRun: false)` moves the cache into the fake trash
  and drops it from `junk`; `reports.count == 1` and the reports file exists;
  `undo` brings it back.
- `scanFiles` finds a seeded duplicate pair; `selectedFileIDs` is empty
  after the scan; `selectAllButNewest` selects exactly one.
- settings round-trip through the suite defaults; `ignore` adds the path and
  a later `remove` of that item reports `.ignoredByUser`.
- `loadApps` lists a fake app; `plan(for:)` returns the bundle first.

**Acceptance**: suite passes; `CleanerService.shared` is never touched by
tests; the components compile (no view tests).

---

### WP11 Cleaner UI A: Overview, Files, Settings — budget 500 — needs WP10

**Creates**
- `Sources/UltraMacCore/Cleaner/UI/CleanerOverviewView.swift`
- `Sources/UltraMacCore/Cleaner/UI/CleanerFilesView.swift`
- `Sources/UltraMacCore/Cleaner/UI/CleanerSettingsSections.swift`

**Views** (all `internal struct …: View`, each `init(service: CleanerService)`):
- `CleanerOverviewView`: `ScrollView` > `VStack(spacing: Look.Space.large)`:
  header (icon, "Cleaner", volume free space line if known, primary
  "Scan" / "Scan Again" button, `CleanerPhaseView`); `FullDiskAccessBanner`
  when `!hasFullDiskAccess`; then a two-column `LazyVGrid` of category tiles
  grouped by risk (sections "Safe to Remove", "Check First", "Keep Unless
  Sure"), each tile `.lookTile(selected:)` with symbol, title, size, item
  count, a checkbox bound to `setCategory`, and `detail` as `.help`. Tiles of
  `unreadableCategories` show "Needs Full Disk Access". Footer bar: total of
  selected categories and "Review…" (opens `CleanerReviewSheet` for
  `junkReviewItems`); a separate "Empty Trash Items…" when `trashItems` is
  non-empty (confirms with `Confirm.destructive("Remove N items from the
  Trash permanently?", "You can't undo this.", action: "Remove")`, then
  `remove(trashItems, .permanent, dryRun: false)`). Latest report shown in a
  `CleanerReportBanner` with Undo (`service.undo`). Starts `scanJunk()` in
  `.task` the first time the page appears.
- `CleanerReviewSheet` (**built in WP10**, specified here; WP11 and WP12 only call it):
  `init(service: CleanerService, title: String, items: [CleanableItem])`.
  List grouped by source title (junk category title; "Large Files"; "Old
  Files"; "Duplicates"; "Similar Images"; app name; "Leftovers of Removed
  Apps"), each row `CleanerItemRow` with a checkbox bound to
  `!excludedItemIDs.contains(id)` (local `@State` set for non-junk items),
  `.quickLookPreview($previewURL)`. Header: count and total of ticked items.
  Buttons: "Cancel", "Dry Run" (`remove(…, .trash, dryRun: true)` and show
  the banner inline, sheet stays open), "Move to Trash" (default button,
  `.keyboardShortcut(.defaultAction)`; Trash is undoable so no extra alert);
  after a real run the sheet closes and the overview shows the banner.
  Risky items in the list start unticked if they were not explicitly
  chosen (the service already never preselects them).
- `CleanerFilesView`: segmented `Picker` (Large & Old / Duplicates / Similar
  Images), "Scan"/"Scan Again" + phase. Large & Old: `Table` with Name,
  Kind (Large/Old), Size, Last Opened, checkbox column; sort by size.
  Duplicates: `List` of `DisclosureGroup`s, one per group: header "N copies
  · X reclaimable" (+ "Some copies share storage, so less space is freed"
  when `clonedItemIDs` non-empty), "Select All but Newest" button; rows
  `CleanerItemRow` bound to `selectedFileIDs`. Similar: same layout without
  the clone note. Bottom bar: "Move N Selected to Trash…" opens
  `CleanerReviewSheet` with `selectedFileItems`. Nothing is selected until
  the user ticks or presses Select All but Newest.
- `CleanerSettingsSections` (the module's `settingsView`, placed inside the
  Form of `ModuleDetailView`): Section "Full Disk Access" (status +
  "Open System Settings…" calling `PermissionKind.fullDiskAccess.request()`
  then `service.refreshPermission()`); Section "Files" (Steppers: "Large
  files from" MB 50…5000, "Old after" days 30…1825; duplicate folders list
  with Add Folder… / Remove; Toggle "Find similar images"; Picker "App
  leftovers" Strict / Also match by name); Section "Ignored" (list of
  ignored paths with Remove, "Add…" via `NSOpenPanel`); Section "History"
  (last reports with date, count, size, Undo when `canUndo`; "Show Log in
  Finder" revealing `OperationLog.defaultURL`).

**Acceptance**: `swift build` passes; `swift test` still passes; no view
calls `FileManager` to delete or move anything (all through
`service.remove`/`service.undo`); every destructive button follows rule 5.

---

### WP12 Cleaner UI B: Apps, Space, System — budget 600 — needs WP10

**Creates**
- `Sources/UltraMacCore/Cleaner/UI/CleanerAppsView.swift`
- `Sources/UltraMacCore/Cleaner/UI/SpaceMapView.swift`
- `Sources/UltraMacCore/Cleaner/UI/CleanerSystemView.swift`

**Views** (`internal`, `init(service: CleanerService)`):
- `CleanerAppsView`: `HSplitView`-free layout: a `List` of apps (search
  field filtering by name or bundle id; sort `Picker`: Size, Name, Last
  Used) with icon, name, version, size, "Last used <relative>"; Apple apps
  shown greyed with "Part of macOS". Selecting an app calls
  `service.plan(for:)` (`.task(id: app.id)`) and shows a detail pane: the
  plan's items as `CleanerItemRow`s with checkboxes starting at
  `plan.preselected`, total of ticked, `blockedReason` text when set, and
  "Uninstall…" (disabled when blocked or nothing ticked) which confirms
  ("Move <App> and N related items to the Trash?", "You can put them back
  from the report until you empty the Trash.", normal alert, Cancel default)
  then `service.remove(ticked, .trash, dryRun: false)`; a running app's
  items come back as `.ownerRunning` in the banner. Below the list a
  section "Leftovers of Removed Apps" (`service.orphans`, all unticked,
  "Review…" opens `CleanerReviewSheet` (from WP10) with the ticked ones).
- `SpaceMapView`: toolbar row with root `Menu` (Home, Choose Folder…),
  "Scan", phase, breadcrumb of the path from the scan root to the current
  node (each crumb a button). Main area: `GeometryReader` + `Canvas`
  drawing `TreemapLayout.squarify` of the current node's children:
  folders tinted `Color.accentColor.opacity(0.18 … 0.35)` by size rank,
  files `.quaternary`, aggregates striped/`.quinary` with "N smaller
  items", restricted nodes with a lock symbol and "Needs Full Disk
  Access". Rounded corners `Look.Radius.row`, 1 pt gaps, labels only when
  the tile is wider than 60 pt. Selection outline 2 pt `Color.primary`.
  Hover highlights the matching row in the side list ("Largest Items",
  20 rows) and vice versa. Below: a horizontal capacity bar from
  `VolumeSpace`: "This folder" (scanned), "Elsewhere on disk" (`elsewhere`),
  "Purgeable" (`purgeable`, help: "macOS frees this by itself when space is
  needed, mostly local Time Machine snapshots."), "Free"; label which
  numbers are on-disk (allocated) bytes. Keyboard (`.focusable()`,
  `.onKeyPress`): ←/→ previous/next tile, ↑/↓ previous/next too, Return
  opens a folder, ⌫ or ⌘[ goes up, Space Quick Look (`.quickLookPreview`),
  ⌘R reveals in Finder; click selects, double-click opens. Context menu:
  Open, Reveal in Finder, Quick Look, "Move to Trash…" — enabled only when
  `service.policy.check(node.url, source: .largeFile) == nil`, otherwise
  disabled with help "Protected"; it builds a `CleanableItem` with
  `CleanableItem.make(url:source: .largeFile, risk: .caution, sizer:)` and
  opens `CleanerReviewSheet`. Animate tile changes with
  `.animation(.smooth(duration: 0.2))` unless Reduce Motion. Accessibility:
  an `.accessibilityChildren` list of tiles with label "name, size" and
  actions Open / Reveal.
- `CleanerSystemView`: Form. Section "Memory": pressure as a label with a
  colored dot (green normal, yellow warning, red critical, gray unknown),
  `Gauge(value: used, in: 0...total)`, rows App Memory, Wired, Compressed,
  Cached Files, Swap Used; footer "macOS keeps free memory busy with caches
  and gives it back when apps need it. There is nothing to free by hand.";
  "Top Processes" list (name, footprint). Refresh with
  `service.refreshSystem()` on appear and every 3 s while visible
  (`Timer.publish`), never in `body`. Section "Startup Items": grouped by
  `StartupScope.title`, row label + program (secondary), badges "Disabled",
  "Runs at Login", "Stays Running"; context menu Reveal in Finder; footer
  button "Open Login Items Settings…" (`SMAppService.openSystemSettingsLoginItems()`).
  Read-only: no disable, unload or delete here.

**Acceptance**: `swift build` passes; `swift test` still passes; no file
system writes in these views except through `service.remove`.

---

### WP13 Integration — budget 250 — needs all

**Creates**
- `Sources/UltraMacCore/Optimiser/Batch/BatchOptimisers.swift`:
  ```swift
  public enum BatchOptimisers {
      public static func standard() -> [any FileOptimiser] {
          let image = ImageFileOptimiser()
          return [image, PDFFileOptimiser(), MediaFileOptimiser(),
                  ArchiveFileOptimiser(imageOptimiser: image), TextFileOptimiser()]
      }
  }
  ```
- `Sources/UltraMacCore/Cleaner/UI/CleanerFeatureView.swift`: like
  `DictationFeatureView`: `GeometryReader` page sized to the proxy, a
  segmented `Picker` over `CleanerSection.allCases` in
  `ToolbarItem(placement: .principal)`, `.navigationTitle("Cleaner")`; pages
  `CleanerOverviewView`, `CleanerFilesView`, `CleanerAppsView`,
  `SpaceMapView`, `CleanerSystemView`, and for `.settings`
  `ModuleDetailView(model: model, moduleID: CleanerModule.moduleID)`.
  `init(model: LauncherModel, service: CleanerService)`. Keyboard ⌘1…⌘6
  switch pages (`.keyboardShortcut` on hidden buttons or the picker items).
- `Tests/UltraMacCoreTests/CleanerIntegrationTests.swift`: `BatchOptimisers.standard()`
  covers every `FileCategory` except `.other` (do not read `settingsView`: it
  creates `CleanerService.shared`);
  `CleanerModule().actions.map(\.id) == ["cleaner.scan"]`; the catalog
  optimiser summary still contains "shows what it saved".

**Edits**
- `Sources/UltraMacCore/Cleaner/CleanerModule.swift`: `settingsView` returns
  `AnyView(CleanerSettingsSections(service: .shared))` (computed, so
  `.shared` is only created when a page is shown); `actions` returns one
  `FunAction(id: "cleaner.scan", title: "Scan for Junk", symbol: "magnifyingglass")`
  that sets `CleanerService.shared.section = .overview` and calls
  `scanJunk(force: true)`. No default shortcut.
- `Sources/UltraMacCore/UI/MainView.swift`, in `detail`'s `.module(let id)`
  case: before the `ModuleDetailView` fallback add
  `else if id == CleanerModule.moduleID { CleanerFeatureView(model: model, service: .shared) }`.
- `Sources/UltraMacCore/Optimiser/Service/OptimiserService.swift`: add
  ```swift
  /// Adds folder-batch results to the history and the ledger.
  public func recordBatch(_ records: [SavingsRecord]) {
      guard !records.isEmpty else { return }
      recent.insert(contentsOf: records.reversed(), at: 0)
      if recent.count > LedgerStore.maxRecords { recent.removeLast(recent.count - LedgerStore.maxRecords) }
      let ledger = ledger
      Task { for record in records { await ledger.append(record) } }
  }
  ```
  and, in the same file, the batch model the page uses (built only when first read):
  ```swift
  @ObservationIgnored public private(set) lazy var batch = OptimiserBatchModel(
      runner: BatchRunner(optimisers: BatchOptimisers.standard()),
      onRecords: { [weak self] records in self?.recordBatch(records) }
  )
  ```
  (The model makes the records with `savingsRecord(folderPath:quality:)`.)
  If the `@Observable` macro rejects `lazy`, use `@ObservationIgnored private var
  batchModel: OptimiserBatchModel?` and a computed `public var batch` that creates
  it on first read.
- `Sources/UltraMacCore/Optimiser/UI/OptimiserSettingsView.swift`: insert
  `OptimiserBatchSection(model: service.batch)` after
  `OptimiserRulesView(service: service)`. Change
  the welcome footer to "Watched folders replace originals with no copy
  kept. Optimise a Folder keeps a backup unless you turn it off."
- `Sources/UltraMacCore/Optimiser/OptimiserModule.swift` and the `optimiser`
  entry in `ModuleCatalog.swift`: summary "Shrinks, converts and cleans
  images that land in folders you choose, optimises whole folders of
  images, PDFs, videos and documents on demand, and shows what it saved."
- `Sources/UltraMacCore/Optimiser/Dashboard/PermissionStatus.swift`:
  `.fullDiskAccess` reason "Lets Optimiser watch folders such as Downloads
  and Desktop, and Cleaner see caches, app leftovers and the Trash."
- `docs/INTERFACE.md`: add rows
  - **Cleaner**: "Pages in the window toolbar: Overview, Files, Apps,
    Space, System, Settings. Scans only read. Nothing is removed without a
    review list; removal moves items to the Trash with Undo, except items
    already in the Trash, which ask first. Safe categories start ticked;
    risky ones, duplicates, large files and orphans never do. Space map:
    arrows move, Return opens, ⌫ goes up, Space previews, ⌘R reveals;
    protected items are shown but cannot be removed. Memory is shown, never
    'freed'."
  - **Optimise a Folder**: "A sheet from the Optimiser page. Estimate is a
    dry run. Files are replaced only when smaller; originals go to a backup
    folder unless turned off; results are listed per file."
- `TODO.md`: under "### Mac cleaner and app cleaner" tick both items and
  add a "Today:" line naming `Cleaner/` and listing what v1 does and does
  not do (no privileged helper; no shell commands; startup items read-only).
  Under "### Optimiser" add a "Today:" sentence for folder batch mode
  (`Optimiser/Batch/`). Under "#### Mole (cleaner)" tick "Clean caches,
  leftovers, installers, system data, Trash, with review", "Full uninstall
  with leftovers", "Disk treemap with drill-down".

**Acceptance**: see the checklist in section 5.

## 4. Safety: deletion pipeline invariants (every package)

These hold for the whole feature. A reviewer rejects any change that breaks one.

1. **One deleter.** Only `DeletionEngine` (via `Trashing` implementations)
   removes or moves user files in the Cleaner. Views and the service never
   call `removeItem`, `trashItem` or `moveItem` on user files. The
   Optimiser removes only its own temp files and, in `BatchReplacer`, the
   original **after** a smaller result is in place (and after its backup
   when backups are on).
2. **Allowlist, never glob.** An item is removable only strictly inside
   the roots its `CleanableSource` allows (`CleanerPathPolicy`), at the
   allowed depth. Roots themselves, home, `~/Library`, system prefixes,
   iCloud, CloudStorage, Keychains, Mail, Messages, Photos/Music/TV
   libraries and Ultra Mac's own data are never removable.
3. **Canonical paths, no symlinked ancestors.** Items carry canonical URLs.
   Right before acting, the engine canonicalises again; any difference
   (an ancestor became a link) skips the item. A symlink item is removed
   as the link, never its target. Scanners never follow symlinks.
4. **Re-stat before acting.** The engine compares an `lstat` snapshot with
   the reviewed one (device, inode, type; size and date for files). Any
   change skips the item with "Changed since the scan".
5. **Trash by default, with undo.** Every removal is a move to the Trash
   recorded with its Trash location; Undo moves it back. Permanent removal
   exists only for items already in the Trash, after a destructive confirm.
6. **Review before removal.** No one-click clean. Every removal shows the
   list of items, their sizes and a total first; Dry Run is always
   available and changes nothing.
7. **Never preselect what can hurt.** Only `CleanerRisk.safe` junk
   categories start selected. Large/old files, duplicates (all copies),
   similar images, orphans, enhanced leftover matches, risky categories:
   unticked until the user ticks them. The engine always keeps at least
   one copy of a duplicate or similar group.
8. **Respect running apps.** Items whose owner app is running are skipped
   and reported, not removed.
9. **No privilege, no shell.** No helper, no `sudo`, no AppleScript, no
   `launchctl`, no `rm`. Folders that need an administrator are reported as
   such. Startup items and memory are read-only. No "free RAM" control.
10. **Honest numbers.** Sizes are on-disk allocated bytes, hard links once.
    Clone-shared duplicates are flagged as freeing less. Purgeable and
    "elsewhere on disk" space are shown as their own items. Bytes "freed"
    by moving to the Trash are labelled as moved until the Trash is emptied.
11. **Log everything.** Every TRASH, DELETE, DRYRUN, SKIP and UNDO is one
    line in `~/Library/Logs/FunMac/cleaner-operations.log`.
12. **Optimiser never grows or loses a file.** A result replaces the
    original only when smaller by both minimums, the original is unchanged
    since the scan (size, date, inode), the result verified (PDF pages and
    text, archive test and entry list, media duration, JSON/SVG re-parse),
    and the backup (when on) succeeded. Extended attributes, permissions and
    dates are carried over; the `com.ultramac.optimised` marker is set.
    Encrypted, signed, animated, hard-linked, locked, iCloud-only and
    editing-format files are left alone.
13. **Tests never touch real user data.** Fake homes in `TempTree`,
    `FolderTrasher`, suite `UserDefaults`, explicit app roots.

## 5. Verification checklist (WP13 runs all of it; every worker runs 1–3)

1. `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift build` — no errors, no new warnings in new files.
2. `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` — all suites pass, including the existing ones.
3. New suites present and passing: `BatchModelTests`, `CleanerFoundationTests`,
   `BatchScannerTests`, `BatchReplacerTests`, `BatchOptimiserTests`,
   `MediaFileOptimiserTests`, `ArchiveFileOptimiserTests`, `BatchRunnerTests`,
   `CleanerPathPolicyTests`, `DeletionEngineTests`, `JunkScannerTests`,
   `LargeOldFinderTests`, `DuplicateFinderTests`, `SimilarImageFinderTests`,
   `LeftoverMatcherTests`, `AppUninstallTests`, `CleanerSystemTests`,
   `SpaceMapTests`, `CleanerServiceTests`, `CleanerIntegrationTests`.
4. `grep -rn "removeItem\|trashItem" Sources/UltraMacCore/Cleaner` → only
   `Safety/DeletionEngine.swift` and `Safety/Trashers.swift`.
5. `grep -rn "Process()" Sources/UltraMacCore/Cleaner` → no hits.
6. `grep -rn "homeDirectoryForCurrentUser\|UserDefaults.standard\|SystemTrasher()" Tests/UltraMacCoreTests/Cleaner* Tests/UltraMacCoreTests/Batch* Tests/UltraMacCoreTests/Deletion* Tests/UltraMacCoreTests/Junk* Tests/UltraMacCoreTests/LargeOld* Tests/UltraMacCoreTests/Duplicate* Tests/UltraMacCoreTests/Similar* Tests/UltraMacCoreTests/Leftover* Tests/UltraMacCoreTests/AppUninstall* Tests/UltraMacCoreTests/SpaceMap*`
   → no hits.
7. `ModuleCatalog.all` contains `cleaner`; installing Cleaner from All
   Features shows a "Cleaner" sidebar row whose page has the six toolbar
   pages (human check on screen, together with motion).
8. Human checks (later, on a real machine, noted in TODO.md): scan with and
   without Full Disk Access; Review → Dry Run → Move to Trash → Undo;
   uninstall a throwaway app; space map keyboard navigation and VoiceOver;
   Optimise a Folder on a copy of a mixed folder, then Restore Originals.

## 6. Out of scope for v1 (decided)

- Privileged helper, `/Library` caches, system logs, Time Machine snapshot
  thinning, DNS flush, Spotlight rebuild, `brew cleanup`/`simctl` commands,
  Docker pruning: not done (user space only, no shell commands).
- Disabling or deleting launch agents: read-only list plus a link to Login
  Items settings.
- Language-file (`.lproj`) removal: never (breaks code signatures).
- Ghostscript, ffmpeg or other GPL tools for PDF/video: not used.
- Text files other than JSON and SVG are never rewritten; plain text,
  Markdown, CSV and source code stay byte-identical.
