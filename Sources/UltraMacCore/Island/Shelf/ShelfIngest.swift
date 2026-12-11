import AppKit
import Foundation
import OSLog
import UniformTypeIdentifiers

private let log = Logger(subsystem: "com.funmac.app", category: "Island")

/// Turns dropped `NSItemProvider`s into shelf items. A real file is linked; anything else
/// (text, a web link, image data, a promised file) is written into the shelf's own folder.
@MainActor
enum ShelfIngest {
    /// Starts loading the providers and returns true if there was anything to load.
    /// Items appear on the shelf once every provider has answered, in drop order.
    @discardableResult
    static func accept(_ providers: [NSItemProvider], into store: ShelfStore) -> Bool {
        guard !providers.isEmpty else { return false }
        // SwiftUI can hand over one provider for several files dragged from
        // Finder, so files are read from the drag pasteboard, which has them all.
        let dragged = draggedFileURLs()
        if !dragged.isEmpty {
            store.add(dragged.map { .file(path: $0.path) })
            return true
        }
        let files = store.files
        Task { @MainActor in
            var pieces: [ShelfPiece] = []
            for provider in providers {
                if let piece = await load(provider, files: files) { pieces.append(piece) }
            }
            if pieces.isEmpty {
                log.notice("A drop on the shelf held nothing the shelf can keep")
            } else {
                store.add(pieces)
            }
        }
        return true
    }

    /// Every file on the drag pasteboard, in drag order. Empty for drops of
    /// text, links or promised files, which go through the providers.
    private static func draggedFileURLs() -> [URL] {
        let objects = NSPasteboard(name: .drag).readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        )
        return (objects as? [URL] ?? []).filter(\.isFileURL)
    }

    /// Best representation first: a file on disk, then image data, a web link, text, then any file.
    private static func load(_ provider: NSItemProvider, files: any ShelfFiles) async -> ShelfPiece? {
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
           let url = await loadFileURL(provider), url.isFileURL {
            return .file(path: url.path)
        }
        if let type = registeredType(of: provider, conformingTo: .image),
           let piece = await loadFile(provider, type: type, suggestedName: provider.suggestedName, files: files) {
            return piece
        }
        if provider.canLoadObject(ofClass: URL.self), let url = await loadWebURL(provider), !url.isFileURL {
            return storeWebLink(url, files: files)
        }
        if provider.canLoadObject(ofClass: String.self), let text = await loadText(provider),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return storeText(text, files: files)
        }
        // Promised files and other data. Skip text and links, which were handled above.
        if let type = registeredType(of: provider, conformingTo: .data) ?? registeredType(of: provider, conformingTo: .item),
           let piece = await loadFile(provider, type: type, suggestedName: provider.suggestedName, files: files) {
            return piece
        }
        return nil
    }

    private static func registeredType(of provider: NSItemProvider, conformingTo parent: UTType) -> UTType? {
        provider.registeredTypeIdentifiers
            .compactMap { UTType($0) }
            .first { $0.conforms(to: parent) && !$0.conforms(to: .url) && !$0.conforms(to: .text) }
    }

    // MARK: Loading

    private static func loadFileURL(_ provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                continuation.resume(returning: fileURL(from: item))
            }
        }
    }

    /// A dropped file URL arrives as `URL`, `NSURL` or the URL's data, depending on the sender.
    nonisolated private static func fileURL(from item: NSSecureCoding?) -> URL? {
        switch item {
        case let url as URL: url
        case let url as NSURL: url as URL
        case let data as Data: URL(dataRepresentation: data, relativeTo: nil)
        default: nil
        }
    }

    private static func loadWebURL(_ provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in continuation.resume(returning: url) }
        }
    }

    private static func loadText(_ provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: String.self) { text, _ in continuation.resume(returning: text) }
        }
    }

    /// Copies the provider's file into a fresh slot. The system deletes its temporary file as
    /// soon as the handler returns, so the copy happens inside it.
    private static func loadFile(_ provider: NSItemProvider, type: UTType, suggestedName: String?, files: any ShelfFiles) async -> ShelfPiece? {
        await withCheckedContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, error in
                guard let url else {
                    if let error { log.error("Shelf could not read a dropped file: \(error.localizedDescription, privacy: .public)") }
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: copyIntoShelf(url, type: type, suggestedName: suggestedName, files: files))
            }
        }
    }

    nonisolated private static func copyIntoShelf(_ source: URL, type: UTType, suggestedName: String?, files: any ShelfFiles) -> ShelfPiece? {
        // The sender's name is best; the temp file's name is the fallback. Make sure it has an extension.
        var name = suggestedName.flatMap { $0.isEmpty ? nil : $0 } ?? source.lastPathComponent
        if (name as NSString).pathExtension.isEmpty {
            let ext = source.pathExtension.isEmpty ? type.preferredFilenameExtension : source.pathExtension
            if let ext { name += "." + ext }
        }
        guard let slot = ShelfStore.reserveSlot(files: files, named: name) else { return nil }
        do {
            try files.copy(from: source.path, to: slot.path)
            return .stored(slot)
        } catch {
            log.error("Shelf could not copy \(slot.fileName, privacy: .public): \(error.localizedDescription, privacy: .public)")
            files.remove(files.storageDirectory + "/" + slot.id.uuidString)
            return nil
        }
    }

    // MARK: Made-here files

    private static func storeWebLink(_ url: URL, files: any ShelfFiles) -> ShelfPiece? {
        guard let data = ShelfNaming.webLocData(for: url),
              let slot = ShelfStore.reserveSlot(files: files, named: ShelfNaming.webLocName(for: url)) else { return nil }
        return write(data, to: slot, files: files)
    }

    private static func storeText(_ text: String, files: any ShelfFiles) -> ShelfPiece? {
        guard let slot = ShelfStore.reserveSlot(files: files, named: ShelfNaming.textFileName(for: text)) else { return nil }
        return write(Data(text.utf8), to: slot, files: files)
    }

    private static func write(_ data: Data, to slot: StoredSlot, files: any ShelfFiles) -> ShelfPiece? {
        do {
            try files.write(data, to: slot.path)
            return .stored(slot)
        } catch {
            log.error("Shelf could not write \(slot.fileName, privacy: .public): \(error.localizedDescription, privacy: .public)")
            files.remove(files.storageDirectory + "/" + slot.id.uuidString)
            return nil
        }
    }
}
