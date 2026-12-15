import Foundation
import PDFKit

/// Re-saves a PDF with PDFKit and keeps the result only when the page count and text survive.
public struct PDFFileOptimiser: FileOptimiser {
    public let id = "batch-pdf"
    public let categories: Set<FileCategory> = [.pdf]
    public var isAvailable: Bool { true }

    /// Documents above this page count are verified by page count only, to keep the check fast.
    private static let textCheckPageLimit = 300

    public init() {}

    public func optimise(input: URL, output: URL, options: BatchOptions) async throws {
        guard let source = PDFDocument(url: input) else { throw EngineError("Not a readable PDF") }
        if source.isEncrypted || source.isLocked { throw BatchSkip(.encrypted) }
        let raw = try Data(contentsOf: input, options: .mappedIfSafe)
        // Re-saving breaks digital signatures, so signed files are left alone.
        if Self.containsSignature(raw) { throw BatchSkip(.signed) }

        let writeOptions: [PDFDocumentWriteOption: Any]
        switch options.quality {
        case .smaller:
            writeOptions = [.saveImagesAsJPEGOption: true, .optimizeImagesForScreenOption: true]
        case .nearLossless:
            // A plain re-save still drops unused objects, which is where the saving comes from.
            writeOptions = [:]
        }
        try Task.checkCancellation()
        guard source.write(to: output, withOptions: writeOptions) else {
            throw EngineError("PDFKit could not save")
        }

        guard let result = PDFDocument(url: output), Self.matches(source, result) else {
            try? FileManager.default.removeItem(at: output)
            throw EngineError("The optimised PDF lost content, so the original was kept")
        }
    }

    private static func containsSignature(_ data: Data) -> Bool {
        ["/ByteRange", "/Type /Sig", "/Type/Sig"].contains { data.range(of: Data($0.utf8)) != nil }
    }

    private static func matches(_ original: PDFDocument, _ copy: PDFDocument) -> Bool {
        let count = original.pageCount
        guard copy.pageCount == count else { return false }
        guard count <= textCheckPageLimit else { return true }
        for index in 0..<count {
            if Task.isCancelled { return false }
            let before = original.page(at: index)?.string ?? ""
            let after = copy.page(at: index)?.string ?? ""
            if before != after { return false }
        }
        return true
    }
}
