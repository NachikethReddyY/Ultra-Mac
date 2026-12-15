import AppKit
import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import Testing
import UniformTypeIdentifiers
@testable import UltraMacCore

/// Runs the WP2 batch optimisers on real files in a `TempTree`. Inputs are checked byte for byte after each run.
@Suite struct BatchOptimiserTests {
    private func noisyImage(size: Int = 400) throws -> CGImage {
        let space = CGColorSpaceCreateDeviceRGB()
        let context = try #require(CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for x in stride(from: 0, to: size, by: 4) {
            for y in stride(from: 0, to: size, by: 4) {
                context.setFillColor(red: .random(in: 0...1), green: .random(in: 0...1), blue: .random(in: 0...1), alpha: 1)
                context.fill(CGRect(x: x, y: y, width: 4, height: 4))
            }
        }
        return try #require(context.makeImage())
    }

    private func writeNoisyJPEG(to url: URL, quality: CGFloat) throws {
        let image = try noisyImage()
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
    }

    private func size(of url: URL) throws -> Int {
        try Data(contentsOf: url).count
    }

    @Test func nearLosslessShrinksNoisyJPEG() async throws {
        let tree = try TempTree("optimiser-jpeg")
        defer { tree.remove() }
        let input = tree.url("photo.jpg")
        try writeNoisyJPEG(to: input, quality: 1.0)
        let before = try Data(contentsOf: input)
        let output = tree.url("out/photo.jpg")
        try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)

        try await ImageFileOptimiser().optimise(input: input, output: output, options: BatchOptions(quality: .nearLossless))

        #expect(try size(of: output) < before.count)
        #expect(try Data(contentsOf: input) == before)
    }

    @Test func estimateOnJPEGIsSmallerThanTheFile() async throws {
        let tree = try TempTree("optimiser-estimate")
        defer { tree.remove() }
        let input = tree.url("photo.jpg")
        try writeNoisyJPEG(to: input, quality: 1.0)
        let before = try Data(contentsOf: input)

        let estimate = try await ImageFileOptimiser().estimate(input: input, options: BatchOptions(quality: .nearLossless))

        #expect(estimate > 0)
        #expect(estimate < Int64(before.count))
        #expect(try Data(contentsOf: input) == before)
    }

    @Test func animatedGIFIsSkipped() async throws {
        let tree = try TempTree("optimiser-gif")
        defer { tree.remove() }
        let input = tree.url("loop.gif")
        let destination = try #require(CGImageDestinationCreateWithURL(input as CFURL, UTType.gif.identifier as CFString, 2, nil))
        CGImageDestinationAddImage(destination, try noisyImage(size: 64), nil)
        CGImageDestinationAddImage(destination, try noisyImage(size: 64), nil)
        #expect(CGImageDestinationFinalize(destination))
        let before = try Data(contentsOf: input)
        let output = tree.url("out/loop.gif")
        try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)

        let rule = FolderRule(folderPath: input.deletingLastPathComponent().path,
                              automations: [Automation(name: "Convert", filter: FilterCondition(), steps: [.convert(.png)])])
        var job = OptimiserJob(path: input.path, ruleID: rule.id)
        job.arrival = .init(signature: try #require(FileSignature(path: input.path)), observed: Date().addingTimeInterval(-2))
        let pipeline = ImagePipeline(router: EngineRouter(engines: [AppleImageEngine()]))
        guard case .skipped(.animated, _) = await FileWorker.run(job, rule: rule, pipeline: pipeline) else {
            Issue.record("Watcher must preserve multi-frame files")
            return
        }
        await #expect(throws: BatchSkip(.animated)) {
            try await ImageFileOptimiser().optimise(input: input, output: output, options: BatchOptions())
        }
        #expect(!FileManager.default.fileExists(atPath: output.path))
        #expect(try Data(contentsOf: input) == before)
    }

    @Test func webpProducesNoOutput() async throws {
        let tree = try TempTree("optimiser-webp")
        defer { tree.remove() }
        let input = try tree.text("picture.webp", "not really a webp image")
        let before = try Data(contentsOf: input)
        let output = tree.url("out/picture.webp")
        try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)

        var failed = false
        do {
            try await ImageFileOptimiser().optimise(input: input, output: output, options: BatchOptions())
        } catch {
            failed = error is BatchSkip || error is EngineError
        }
        #expect(failed)
        #expect(!FileManager.default.fileExists(atPath: output.path))
        #expect(try Data(contentsOf: input) == before)
    }

    /// Builds a multi-page PDF from noisy pictures, so re-saving with JPEG images makes it smaller.
    private func writeNoisyPDF(to url: URL, pages: Int) throws {
        let document = PDFDocument()
        for index in 0..<pages {
            let image = NSImage(cgImage: try noisyImage(), size: NSSize(width: 400, height: 400))
            let page = try #require(PDFPage(image: image))
            document.insert(page, at: index)
        }
        #expect(document.write(to: url))
    }

    @Test func smallerPDFKeepsPageCount() async throws {
        let tree = try TempTree("optimiser-pdf")
        defer { tree.remove() }
        let input = tree.url("scan.pdf")
        try writeNoisyPDF(to: input, pages: 2)
        let before = try Data(contentsOf: input)
        let output = tree.url("out/scan.pdf")
        try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)

        try await PDFFileOptimiser().optimise(input: input, output: output, options: BatchOptions(quality: .smaller))

        let result = try #require(PDFDocument(url: output))
        #expect(result.pageCount == 2)
        #expect(FileManager.default.fileExists(atPath: output.path))
        #expect(try Data(contentsOf: input) == before)
    }

    @Test func signedLookingPDFIsSkipped() async throws {
        let tree = try TempTree("optimiser-signed")
        defer { tree.remove() }
        let input = tree.url("signed.pdf")
        try writeNoisyPDF(to: input, pages: 1)
        var bytes = try Data(contentsOf: input)
        bytes.append(Data("\n% /ByteRange [0 10 20 30]\n".utf8))
        try bytes.write(to: input)
        let output = tree.url("out/signed.pdf")
        try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)

        await #expect(throws: BatchSkip(.signed)) {
            try await PDFFileOptimiser().optimise(input: input, output: output, options: BatchOptions())
        }
        #expect(!FileManager.default.fileExists(atPath: output.path))
        #expect(try Data(contentsOf: input) == bytes)
    }

    @Test func jsonMinifiesAndKeepsEscapes() throws {
        let input = Data(#"{ "a" : [1, 2 ], "s": "x y\" z" }"#.utf8)
        let minified = try #require(TextFileOptimiser.minifyJSON(input))
        #expect(String(decoding: minified, as: UTF8.self) == #"{"a":[1,2],"s":"x y\" z"}"#)
    }

    @Test func invalidJSONIsNil() {
        #expect(TextFileOptimiser.minifyJSON(Data("{ \"a\": [1, 2 }".utf8)) == nil)
    }

    @Test func svgWithCommentAndIndentationShrinksAndParses() throws {
        let svg = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!-- a comment that can go -->
        <svg xmlns="http://www.w3.org/2000/svg" width="10" height="10">
            <rect x="1" y="1" width="8" height="8" />
            <circle cx="5" cy="5" r="2" />
        </svg>
        """
        let input = Data(svg.utf8)
        let minified = try #require(TextFileOptimiser.minifySVG(input))
        #expect(minified.count < input.count)
        #expect(XMLParser(data: minified).parse())
        #expect(!String(decoding: minified, as: UTF8.self).contains("a comment"))
    }

    @Test func svgTextKeepsItsWhitespace() throws {
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg">
            <text>  two   spaces  </text>
        </svg>
        """
        let minified = try #require(TextFileOptimiser.minifySVG(Data(svg.utf8)))
        #expect(String(decoding: minified, as: UTF8.self).contains("<text>  two   spaces  </text>"))
    }

    @Test func textOptimiserWritesMinifiedJSON() async throws {
        let tree = try TempTree("optimiser-json")
        defer { tree.remove() }
        let input = try tree.text("data.json", "{\n  \"a\" : [1, 2 ]\n}\n")
        let before = try Data(contentsOf: input)
        let output = tree.url("out/data.json")
        try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)

        try await TextFileOptimiser().optimise(input: input, output: output, options: BatchOptions())

        #expect(String(decoding: try Data(contentsOf: output), as: UTF8.self) == #"{"a":[1,2]}"#)
        #expect(try Data(contentsOf: input) == before)
    }
}
