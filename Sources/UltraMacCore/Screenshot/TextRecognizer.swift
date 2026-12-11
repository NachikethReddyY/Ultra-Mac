import CoreGraphics
import CoreText
import Foundation
import OSLog
import Vision

/// Text and codes found in one image. `codes` are the payloads of QR and
/// other barcodes, de-duplicated, in the order they were found.
public struct OCRResult: Sendable, Equatable {
    public var lines: [TextLine]
    public var codes: [String]

    public init(lines: [TextLine], codes: [String]) {
        self.lines = lines
        self.codes = codes
    }
}

/// On-device text and code recognition with Vision. Nothing leaves the Mac.
public enum TextRecognizer {
    /// The barcode types worth reading from a screen: QR codes and the common
    /// product, shipping and document codes.
    static let symbologies: [VNBarcodeSymbology] = [.qr, .aztec, .pdf417, .dataMatrix, .code128, .ean13]

    public static func lines(in image: CGImage) async throws -> [TextLine] {
        try await recognize(in: image).lines
    }

    /// Reads the text and the codes in one pass over the image. Vision's `perform`
    /// blocks for as long as recognition takes, so it runs on a detached task and
    /// never on the caller's actor, even when the caller is the main actor.
    public static func recognize(in image: CGImage) async throws -> OCRResult {
        try await Task.detached(priority: .userInitiated) {
            try recognizeNow(in: image)
        }.value
    }

    /// The blocking pass behind `recognize`. Call it only off the main thread.
    public static func recognizeNow(in image: CGImage) throws -> OCRResult {
        let textRequest = VNRecognizeTextRequest()
        configure(textRequest)
        let codeRequest = VNDetectBarcodesRequest()
        codeRequest.symbologies = symbologies
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([textRequest, codeRequest])

        let payloads = (codeRequest.results ?? []).compactMap(\.payloadStringValue)
        return OCRResult(lines: textLines(from: textRequest), codes: uniqueInOrder(payloads))
    }

    /// Loads Vision's text models in the background. The first recognition after
    /// a cold start can take many seconds while they load (26 s was measured), so
    /// this runs once at launch and a capture never pays for it.
    public static func prewarm() {
        Task.detached(priority: .utility) {
            guard let sample = sampleImage() else { return }
            let started = Date()
            _ = try? recognizeNow(in: sample)
            ScreenshotLog.log.info("OCR warmed up in \(Date().timeIntervalSince(started), format: .fixed(precision: 2))s")
        }
    }

    /// A small picture with a word in it, so warming up loads the text models
    /// rather than stopping at "no text here".
    private static func sampleImage() -> CGImage? {
        let width = 240, height = 60
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("Helvetica" as CFString, 32, nil)
        let text = NSAttributedString(string: "Warm up", attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0, green: 0, blue: 0, alpha: 1),
        ])
        context.textPosition = CGPoint(x: 12, y: 16)
        CTLineDraw(CTLineCreateWithAttributedString(text), context)
        return context.makeImage()
    }

    private static func configure(_ request: VNRecognizeTextRequest) {
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        // Vision's default is English only. Detecting the language reads the
        // other languages it supports as well.
        request.automaticallyDetectsLanguage = true
    }

    /// The completion handler hands over a `VNRequest`, so this takes the base type.
    private static func textLines(from request: VNRequest) -> [TextLine] {
        let observations = request.results as? [VNRecognizedTextObservation] ?? []
        return observations.compactMap { observation -> TextLine? in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            return TextLine(text: candidate.string, box: observation.boundingBox)
        }
    }

    private static func uniqueInOrder(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }
}
