import Foundation

/// ZIP and ZIP-based documents (docx, xlsx, pptx, odt, ods, odp, epub). Extracts into a private
/// folder, optionally re-optimises the images inside, repacks with /usr/bin/zip in the original
/// entry order (`mimetype` first and stored, for EPUB and ODF) and verifies the result.
public struct ArchiveFileOptimiser: FileOptimiser {
    public let id = "batch-archive"
    public let categories: Set<FileCategory> = [.archive, .officeDocument]
    public var isAvailable: Bool {
        FileManager.default.isExecutableFile(atPath: Self.zipTool.path)
            && FileManager.default.isExecutableFile(atPath: Self.unzipTool.path)
    }

    private let imageOptimiser: (any FileOptimiser)?

    private static let zipTool = URL(fileURLWithPath: "/usr/bin/zip")
    private static let unzipTool = URL(fileURLWithPath: "/usr/bin/unzip")
    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg"]
    /// Passed to unzip so that it reports "password" errors instead of prompting.
    private static let placeholderPassword = "ultramac-no-password"

    /// `imageOptimiser` re-optimises PNG and JPEG files inside the archive when given.
    public init(imageOptimiser: (any FileOptimiser)? = nil) {
        self.imageOptimiser = imageOptimiser
    }

    public func optimise(input: URL, output: URL, options: BatchOptions) async throws {
        guard categories.contains(FileCategory(pathExtension: input.pathExtension)) else {
            throw BatchSkip(.unsupported)
        }
        let entries = try await listEntries(of: input)
        try await rejectEncrypted(input)

        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("ultramac-archive-\(UUID().uuidString)", isDirectory: true)
        let extracted = work.appendingPathComponent("files", isDirectory: true)
        let scratch = work.appendingPathComponent("scratch", isDirectory: true)
        try FileManager.default.createDirectory(at: extracted, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }

        try await extract(input, into: extracted)
        try checkTree(extracted)

        if let imageOptimiser, options.categories.contains(.image) {
            await reoptimiseImages(in: extracted, using: imageOptimiser, scratch: scratch, options: options)
        }

        let expected = repackOrder(fileEntries(entries))
        try await repack(expected, from: extracted, to: output)
        try await verify(output, expected: expected)
    }

    // MARK: Listing and safety checks

    /// Every entry name. Rejects empty archives and names that could escape the extraction folder.
    private func listEntries(of input: URL) async throws -> [String] {
        let listing = try await ProcessRunner.runCancellable(Self.unzipTool, ["-Z1", input.path])
        guard listing.status == 0 else { throw EngineError("unzip could not list \(input.lastPathComponent)") }
        let entries = lines(listing.stdout)
        guard !fileEntries(entries).isEmpty else { throw BatchSkip(.unsupported) }
        for name in entries where isUnsafe(name) {
            throw BatchSkip(.unsupported)
        }
        return entries
    }

    private func isUnsafe(_ name: String) -> Bool {
        name.hasPrefix("/") || name.contains("\\") || name.split(separator: "/").contains("..")
    }

    private func rejectEncrypted(_ input: URL) async throws {
        let verbose = try await ProcessRunner.runCancellable(Self.unzipTool, ["-Z", "-v", input.path])
        let text = String(decoding: verbose.stdout, as: UTF8.self)
        if text.range(of: #"file security status:\s+encrypted"#, options: .regularExpression) != nil {
            throw BatchSkip(.encrypted)
        }
    }

    private func extract(_ input: URL, into folder: URL) async throws {
        let result = try await ProcessRunner.runCancellable(Self.unzipTool,
                                           ["-qq", "-o", "-P", Self.placeholderPassword, input.path, "-d", folder.path])
        guard result.status == 0 else {
            let message = result.stderr + String(decoding: result.stdout, as: UTF8.self)
            if message.localizedCaseInsensitiveContains("password") { throw BatchSkip(.encrypted) }
            throw EngineError("unzip failed (\(result.status))")
        }
    }

    /// Any link, or any file whose canonical path is not inside the extraction folder, skips the archive.
    private func checkTree(_ folder: URL) throws {
        guard let realFolder = CleanerPath.realPath(folder.path) else { throw EngineError("Extraction folder is missing") }
        let root = URL(fileURLWithPath: realFolder, isDirectory: true)
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey]) else {
            throw EngineError("Extraction folder cannot be read")
        }
        for case let url as URL in walker {
            try Task.checkCancellation()
            let isLink = (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? true
            guard !isLink, let canonical = CleanerPath.canonical(url), CleanerPath.isInside(canonical, root) else {
                throw BatchSkip(.unsupported)
            }
        }
    }

    // MARK: Image re-optimisation

    /// Replaces an image only with a smaller result. Per-image skips and failures are ignored.
    private func reoptimiseImages(in folder: URL, using optimiser: any FileOptimiser, scratch: URL, options: BatchOptions) async {
        for image in imageFiles(in: folder) {
            if Task.isCancelled { return }
            let candidate = scratch.appendingPathComponent("\(UUID().uuidString).\(image.pathExtension)")
            do {
                try await optimiser.optimise(input: image, output: candidate, options: options)
            } catch {
                continue
            }
            let before = Self.size(of: image)
            let after = Self.size(of: candidate)
            guard after > 0, after < before else {
                try? FileManager.default.removeItem(at: candidate)
                continue
            }
            _ = try? FileManager.default.replaceItemAt(image, withItemAt: candidate)
        }
    }

    private func imageFiles(in folder: URL) -> [URL] {
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { return [] }
        var images: [URL] = []
        for case let url as URL in walker where Self.imageExtensions.contains(url.pathExtension.lowercased()) {
            images.append(url)
        }
        return images
    }

    private static func size(of url: URL) -> Int64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }

    // MARK: Repack and verify

    /// File entries only (no directory entries), in archive order.
    private func fileEntries(_ names: [String]) -> [String] {
        names.filter { !$0.hasSuffix("/") }
    }

    /// `mimetype` goes first when present; the rest keep their original order.
    private func repackOrder(_ files: [String]) -> [String] {
        guard files.contains("mimetype") else { return files }
        return ["mimetype"] + files.filter { $0 != "mimetype" }
    }

    private func repack(_ order: [String], from folder: URL, to output: URL) async throws {
        var rest = order
        if let index = rest.firstIndex(of: "mimetype") {
            rest.remove(at: index)
            let stored = try await ProcessRunner.runCancellable(Self.zipTool, ["-X", "-0", "-q", "-nw", output.path, "mimetype"], in: folder)
            guard stored.status == 0 else { throw EngineError("zip failed (\(stored.status))") }
        }
        guard !rest.isEmpty else { return }
        let list = Data((rest.joined(separator: "\n") + "\n").utf8)
        let deflated = try await ProcessRunner.runCancellable(Self.zipTool, ["-X", "-9", "-q", "-D", "-nw", output.path, "-@"],
                                             in: folder, stdin: list)
        guard deflated.status == 0 else { throw EngineError("zip failed (\(deflated.status))") }
    }

    private func verify(_ output: URL, expected: [String]) async throws {
        let test = try? await ProcessRunner.runCancellable(Self.unzipTool, ["-tqq", output.path])
        let listing = try? await ProcessRunner.runCancellable(Self.unzipTool, ["-Z1", output.path])
        let actual = listing.map { fileEntries(lines($0.stdout)) }
        guard test?.status == 0, listing?.status == 0, actual == expected else {
            try? FileManager.default.removeItem(at: output)
            throw EngineError("Repacked archive did not verify")
        }
    }

    private func lines(_ data: Data) -> [String] {
        String(decoding: data, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .map(String.init)
    }
}
