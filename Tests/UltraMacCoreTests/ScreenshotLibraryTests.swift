import CoreGraphics
import CoreText
import Foundation
import Testing
@testable import UltraMacCore

struct ScreenshotLibraryTests {
    private func makeLibrary() throws -> (ScreenshotLibrary, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ScreenshotLibraryTests-\(UUID().uuidString)", isDirectory: true)
        return (try ScreenshotLibrary(directory: dir), dir)
    }

    /// Adds a shot and writes a stand-in file for it, so pruning sees it as present.
    @discardableResult
    private func add(
        _ library: ScreenshotLibrary, text: String, summary: String? = nil, app: String? = nil,
        codes: String = "", at date: Date = Date(), writeFile: Bool = true
    ) throws -> LibraryShot {
        let id = UUID().uuidString
        let shot = LibraryShot(
            id: id, createdAt: date, appName: app, width: 10, height: 10,
            fileName: ScreenshotLibrary.newFileName(date: date, fileExtension: "heic", id: id),
            ocrText: text, codes: codes, summary: summary
        )
        if writeFile {
            let url = library.url(for: shot)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([0]).write(to: url)
        }
        try library.add(shot)
        return shot
    }

    @Test func addedShotIsFoundByAWordInItsText() throws {
        let (library, dir) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: dir) }
        let shot = try add(library, text: "Invoice total 42.00\nDue Friday")
        try add(library, text: "Something unrelated")

        let hits = try library.search("invoice")
        #expect(hits.map(\.id) == [shot.id])
        #expect(try library.count() == 2)
    }

    @Test func searchMatchesPrefixesOfEveryWord() throws {
        let (library, dir) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: dir) }
        let both = try add(library, text: "Invoice total 42.00")
        try add(library, text: "Invoice draft")
        try add(library, text: "Grand total")

        #expect(try library.search("inv tot").map(\.id) == [both.id])
        #expect(try library.search("INV").count == 2)
        #expect(try library.search("zzz").isEmpty)
    }

    @Test func searchCoversTitleAppAndCodes() throws {
        let (library, dir) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: dir) }
        let titled = try add(library, text: "", summary: "Flight booking confirmation")
        let fromApp = try add(library, text: "hello", app: "Safari")
        let coded = try add(library, text: "", codes: "https://example.com/ticket")

        #expect(try library.search("booking").map(\.id) == [titled.id])
        #expect(try library.search("safari").map(\.id) == [fromApp.id])
        #expect(try library.search("ticket").map(\.id) == [coded.id])
    }

    @Test func diacriticsAreIgnored() throws {
        let (library, dir) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: dir) }
        let shot = try add(library, text: "Café résumé")
        #expect(try library.search("cafe resume").map(\.id) == [shot.id])
    }

    @Test func betterMatchRanksFirst() throws {
        let (library, dir) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: dir) }
        let weak = try add(
            library,
            text: "A long page of notes where the word kettle appears once among many other words about lots of things"
        )
        let strong = try add(library, text: "kettle kettle kettle")
        let hits = try library.search("kettle")
        #expect(hits.map(\.id) == [strong.id, weak.id])
    }

    @Test func snippetShowsTheMatchedText() throws {
        let (library, dir) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: dir) }
        try add(library, text: "Lots of words before the important password reset link and more words after it")
        let snippet = try #require(try library.search("password").first?.snippet)
        #expect(snippet.contains("password"))
    }

    @Test func emptyQueryListsMostRecentFirst() throws {
        let (library, dir) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: dir) }
        let now = Date()
        let old = try add(library, text: "old", at: now.addingTimeInterval(-3600))
        let new = try add(library, text: "new", at: now)
        let hits = try library.search("   ")
        #expect(hits.map(\.id) == [new.id, old.id])
        #expect(hits.allSatisfy { $0.snippet == nil })
    }

    @Test func deleteRemovesTheRowTheIndexAndTheFile() throws {
        let (library, dir) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: dir) }
        let shot = try add(library, text: "delete me please")
        try library.delete(shot)
        #expect(try library.count() == 0)
        #expect(try library.search("delete").isEmpty)
        #expect(!FileManager.default.fileExists(atPath: library.url(for: shot).path))
    }

    @Test func pruneRemovesShotsOlderThanTheCutoff() throws {
        let (library, dir) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: dir) }
        let now = Date()
        let old = try add(library, text: "ancient", at: now.addingTimeInterval(-100 * 86400))
        let kept = try add(library, text: "fresh", at: now)

        let removed = try library.prune(before: now.addingTimeInterval(-90 * 86400))
        #expect(removed == 1)
        #expect(try library.recent().map(\.id) == [kept.id])
        #expect(try library.search("ancient").isEmpty)
        #expect(!FileManager.default.fileExists(atPath: library.url(for: old).path))
    }

    @Test func pruneRemovesShotsWhoseFileIsGone() throws {
        let (library, dir) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: dir) }
        try add(library, text: "missing", writeFile: false)
        let kept = try add(library, text: "present")

        #expect(try library.prune(before: nil) == 1)
        #expect(try library.recent().map(\.id) == [kept.id])
        #expect(try library.prune(before: nil) == 0)
    }

    @Test func copyableTextJoinsLinesAndCodes() {
        func shot(_ text: String, _ codes: String) -> LibraryShot {
            LibraryShot(createdAt: Date(), appName: nil, width: 1, height: 1, fileName: "x", ocrText: text, codes: codes, summary: nil)
        }
        #expect(shot("a", "").copyableText == "a")
        #expect(shot("", "c").copyableText == "c")
        #expect(shot("a", "c").copyableText == "a\n\nc")
    }

    @Test func newFileNameIsFiledByMonthWithATimestamp() {
        var parts = DateComponents()
        (parts.year, parts.month, parts.day, parts.hour, parts.minute, parts.second) = (2026, 3, 7, 9, 5, 2)
        let date = Calendar.current.date(from: parts)!
        let name = ScreenshotLibrary.newFileName(date: date, fileExtension: "heic", id: "ABCDEF12-3456")
        #expect(name == "2026-03/20260307-090502-ABCDEF12.heic")
    }
}

@MainActor
struct ScreenshotLibrarySettingsTests {
    private func defaults() -> UserDefaults {
        let name = "ScreenshotLibrarySettingsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func afterCaptureDefaultsToCopyOnly() {
        let defaults = defaults()
        #expect(ScreenshotSettings.afterCapture(defaults: defaults) == .copy)
        ScreenshotSettings.setAfterCapture(.copyAndSave, defaults: defaults)
        #expect(ScreenshotSettings.afterCapture(defaults: defaults) == .copyAndSave)
        defaults.set("nonsense", forKey: ScreenshotSettings.afterCaptureKey)
        #expect(ScreenshotSettings.afterCapture(defaults: defaults) == .copy)
    }

    @Test func retentionDefaultsToNinetyDays() {
        let defaults = defaults()
        #expect(ScreenshotSettings.libraryRetention(defaults: defaults) == .days90)
        ScreenshotSettings.setLibraryRetention(.forever, defaults: defaults)
        #expect(ScreenshotSettings.libraryRetention(defaults: defaults) == .forever)
    }

    @Test func retentionCutoffs() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(LibraryRetention.days30.cutoff(now: now, calendar: calendar) == now.addingTimeInterval(-30 * 86400))
        #expect(LibraryRetention.days90.cutoff(now: now, calendar: calendar) == now.addingTimeInterval(-90 * 86400))
        #expect(LibraryRetention.year.cutoff(now: now, calendar: calendar) == calendar.date(byAdding: .year, value: -1, to: now))
        #expect(LibraryRetention.forever.cutoff(now: now, calendar: calendar) == nil)
    }
}

@MainActor
struct CaptureTextMessageTests {
    private func lines(_ count: Int) -> [TextLine] {
        (0..<count).map { TextLine(text: "line \($0)", box: .zero) }
    }

    @Test func messages() {
        #expect(ScreenshotModule.copiedMessage(OCRResult(lines: lines(1), codes: [])) == "Copied 1 line")
        #expect(ScreenshotModule.copiedMessage(OCRResult(lines: lines(4), codes: [])) == "Copied 4 lines")
        #expect(ScreenshotModule.copiedMessage(OCRResult(lines: [], codes: ["https://a.b"])) == "Copied code: https://a.b")
        #expect(ScreenshotModule.copiedMessage(OCRResult(lines: lines(2), codes: ["x"])) == "Copied 2 lines and 1 code")
        #expect(ScreenshotModule.copiedMessage(OCRResult(lines: lines(1), codes: ["x", "y"])) == "Copied 1 line and 2 codes")
    }

    @Test func longCodeIsShortened() {
        let code = String(repeating: "a", count: 200)
        let message = ScreenshotModule.copiedMessage(OCRResult(lines: [], codes: [code]))
        #expect(message == "Copied code: " + String(repeating: "a", count: 60))
    }
}

/// Runs real Vision recognition. The first run on a machine can take many seconds
/// while the language models load, so CI skips it.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CI"] == nil, "loads Vision's text models, slow on CI"))
struct TextRecognizerVisionTests {
    private func rendered(_ text: String) -> CGImage {
        let width = 900, height = 120
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("Helvetica" as CFString, 48, nil)
        let string = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0, green: 0, blue: 0, alpha: 1),
        ])
        context.textPosition = CGPoint(x: 24, y: 40)
        CTLineDraw(CTLineCreateWithAttributedString(string), context)
        return context.makeImage()!
    }

    @Test func readsRenderedText() async throws {
        let image = rendered("Quarterly revenue report")
        let result = try await TextRecognizer.recognize(in: image)
        let text = result.lines.map(\.text).joined(separator: " ").lowercased()
        #expect(text.contains("quarterly"))
        #expect(text.contains("revenue"))
        #expect(result.codes.isEmpty)
    }

    @Test func recognizeNowWorksOffTheMainThread() throws {
        let result = try TextRecognizer.recognizeNow(in: rendered("Hello Vision"))
        #expect(result.lines.map(\.text).joined(separator: " ").lowercased().contains("hello"))
    }
}
