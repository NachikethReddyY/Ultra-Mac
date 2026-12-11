import AppKit
import Foundation
import Observation
import OSLog

private let log = Logger(subsystem: "com.funmac.app", category: "Island")

/// Zipping with the system's `ditto`, so the archive opens anywhere and keeps Finder metadata.
enum ShelfZip {
    enum Failure: Error { case nothingToZip, dittoFailed(Int32) }

    static let dittoPath = "/usr/bin/ditto"

    static func dittoArguments(source: String, destination: String) -> [String] {
        ["-c", "-k", "--sequesterRsrc", "--keepParent", source, destination]
    }

    /// Zips `paths` into `slot`. One path is zipped as it is; several are first gathered into a
    /// folder called "Archive" so the zip has one tidy top level. Blocking: call off the main actor.
    nonisolated static func zip(paths: [String], into slot: StoredSlot) throws {
        guard let first = paths.first else { throw Failure.nothingToZip }
        var staging: URL?
        defer { if let staging { try? FileManager.default.removeItem(at: staging) } }

        let source: String
        if paths.count == 1 {
            source = first
        } else {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("ultramac-shelf-\(UUID().uuidString)", isDirectory: true)
            let folder = root.appendingPathComponent("Archive", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            staging = root
            var taken: Set<String> = []
            for path in paths {
                let name = ShelfNaming.uniqueName((path as NSString).lastPathComponent, avoiding: taken)
                taken.insert(name)
                try FileManager.default.copyItem(atPath: path, toPath: folder.appendingPathComponent(name).path)
            }
            source = folder.path
        }
        let output = try ProcessRunner.run(URL(fileURLWithPath: dittoPath), dittoArguments(source: source, destination: slot.path), timeout: .seconds(900))
        guard output.status == 0 else {
            log.error("ditto failed (\(output.status)): \(output.stderr, privacy: .public)")
            throw Failure.dittoFailed(output.status)
        }
    }
}

/// Shrinking shelf files with the Optimiser's batch runner. Images, PDFs and videos only.
enum ShelfShrink {
    static let categories: Set<FileCategory> = [.image, .pdf, .video]

    static func canShrink(path: String) -> Bool {
        categories.contains(FileCategory(pathExtension: (path as NSString).pathExtension))
    }

    /// The batch entries for the files that can be shrunk. Files that cannot be read are left out.
    static func batchFiles(for paths: [String]) -> [BatchFile] {
        paths.compactMap { path in
            guard canShrink(path: path),
                  let attributes = try? FileManager.default.attributesOfItem(atPath: path),
                  let bytes = (attributes[.size] as? NSNumber)?.int64Value else { return nil }
            let name = (path as NSString).lastPathComponent
            return BatchFile(
                url: URL(fileURLWithPath: path), relativePath: name,
                category: FileCategory(pathExtension: (path as NSString).pathExtension),
                bytes: bytes, modified: (attributes[.modificationDate] as? Date) ?? .distantPast
            )
        }
    }

    /// Runs the optimisers over `paths`, replacing each file in place. Originals are backed up first.
    nonisolated static func run(paths: [String]) async -> BatchSummary {
        let files = batchFiles(for: paths)
        guard !files.isEmpty else { return BatchSummary() }
        let runner = BatchRunner(optimisers: BatchOptimisers.standard())
        var options = BatchOptions()
        options.categories = categories
        let report = await runner.run(files, options: options) { _ in }
        return report.summary
    }
}

/// What the shelf's buttons and menus do. Holds the one-line status shown under the tiles.
@MainActor
@Observable
final class ShelfActions {
    let store: ShelfStore
    /// A short message about the last action, cleared after a few seconds.
    private(set) var status: String?
    private(set) var isBusy = false
    @ObservationIgnored private var statusTask: Task<Void, Never>?

    init(store: ShelfStore) {
        self.store = store
    }

    // MARK: Finder

    func open(_ ids: Set<ShelfItem.ID>) {
        for url in store.urls(for: ids) { NSWorkspace.shared.open(url) }
    }

    func reveal(_ ids: Set<ShelfItem.ID>) {
        let urls = store.urls(for: ids)
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    // MARK: Sending

    func airDrop(_ ids: Set<ShelfItem.ID>) {
        let urls = store.urls(for: ids)
        guard !urls.isEmpty else { return }
        guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: urls) else {
            log.notice("AirDrop is not available for these items")
            show("AirDrop is not available")
            return
        }
        service.perform(withItems: urls)
    }

    // MARK: Changing the shelf

    func remove(_ ids: Set<ShelfItem.ID>) {
        store.remove(ids)
    }

    func clearAll() {
        store.clear()
    }

    /// Zips the items and puts the zip on the shelf as a new item.
    func zip(_ ids: Set<ShelfItem.ID>) {
        let selected = store.items.filter { ids.contains($0.id) }
        let paths = selected.compactMap { store.path(for: $0) }
        guard !paths.isEmpty, !isBusy else { return }
        let files = store.files
        guard let slot = ShelfStore.reserveSlot(files: files, named: ShelfNaming.zipName(for: selected.map(\.name))) else {
            show("Could not make a zip")
            return
        }
        isBusy = true
        show("Compressing…", clearAfter: nil)
        Task { @MainActor in
            let result = await Task.detached { Result { try ShelfZip.zip(paths: paths, into: slot) } }.value
            isBusy = false
            switch result {
            case .success:
                store.add([.stored(slot)])
                show("Added \(slot.fileName)")
            case .failure(let error):
                log.error("Shelf zip failed: \(String(describing: error), privacy: .public)")
                files.remove(files.storageDirectory + "/" + slot.id.uuidString)
                show("Compressing failed")
            }
        }
    }

    /// Whether any of these items is something the Optimiser can shrink.
    func canShrink(_ ids: Set<ShelfItem.ID>) -> Bool {
        store.items.contains { item in
            ids.contains(item.id) && (store.path(for: item).map(ShelfShrink.canShrink(path:)) ?? false)
        }
    }

    /// Shrinks the images, PDFs and videos in place, keeping a backup of each original.
    func shrink(_ ids: Set<ShelfItem.ID>) {
        let paths = store.items.filter { ids.contains($0.id) }.compactMap { store.path(for: $0) }.filter(ShelfShrink.canShrink(path:))
        guard !paths.isEmpty, !isBusy else { return }
        isBusy = true
        show("Shrinking…", clearAfter: nil)
        Task { @MainActor in
            let summary = await ShelfShrink.run(paths: paths)
            isBusy = false
            if summary.changed > 0 {
                let saved = ByteCountFormatter.string(fromByteCount: summary.bytesSaved, countStyle: .file)
                show("Saved \(saved)")
            } else if summary.failed > 0 {
                show("Could not shrink")
            } else {
                show("Already small")
            }
        }
    }

    private func show(_ message: String, clearAfter seconds: Double? = 4) {
        status = message
        statusTask?.cancel()
        guard let seconds else { return }
        statusTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.status = nil
        }
    }
}
