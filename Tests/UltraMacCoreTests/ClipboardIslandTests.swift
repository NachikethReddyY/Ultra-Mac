import Foundation
import Testing
@testable import UltraMacCore

struct ClipboardIslandTests {
    private let now = Date(timeIntervalSince1970: 7_000_000)

    private func item(_ payload: ClipboardPayload, app: String? = nil, usedAgo seconds: TimeInterval = 0) -> ClipboardItem {
        ClipboardItem(payload: payload, sourceAppBundleID: nil, sourceAppName: app,
                      createdAt: now, lastUsedAt: now.addingTimeInterval(-seconds))
    }

    @Test func testFilterKeepsItsKindsInOrder() {
        let text = item(.text("a"))
        let rich = item(.richText(rtf: Data(), plain: "b"))
        let image = item(.image(fileName: "i.png", width: 1, height: 1))
        let file = item(.files([URL(fileURLWithPath: "/tmp/f")]))
        let all = [text, image, file, rich]

        #expect(ClipboardIslandFilter.all.matching(all) == all)
        #expect(ClipboardIslandFilter.text.matching(all) == [text, rich])
        #expect(ClipboardIslandFilter.images.matching(all) == [image])
        #expect(ClipboardIslandFilter.images.matching([text, file]).isEmpty)
    }

    @Test func testFilterCyclesThroughThreeAndWraps() {
        #expect(ClipboardIslandFilter.all.cycled() == .text)
        #expect(ClipboardIslandFilter.text.cycled() == .images)
        #expect(ClipboardIslandFilter.images.cycled() == .all)
    }

    @Test func testFilterTitlesAndEmptyMessages() {
        #expect(ClipboardIslandFilter.allCases.map(\.title) == ["All", "Text", "Images"])
        #expect(ClipboardIslandFilter.all.emptyTitle == "Nothing copied yet")
        #expect(ClipboardIslandFilter.text.emptyTitle == "No text copied yet")
        #expect(ClipboardIslandFilter.images.emptyTitle == "No images copied yet")
    }

    @Test func testSourceIsAppNameOrKind() {
        #expect(ClipboardIslandText.source(for: item(.text("a"), app: "Safari")) == "Safari")
        #expect(ClipboardIslandText.source(for: item(.text("a"), app: "")) == "Text")
        #expect(ClipboardIslandText.source(for: item(.richText(rtf: Data(), plain: "a"))) == "Text")
        #expect(ClipboardIslandText.source(for: item(.image(fileName: "i.png", width: 1, height: 1))) == "Image")
        #expect(ClipboardIslandText.source(for: item(.files([URL(fileURLWithPath: "/tmp/f")]))) == "File")
    }

    @Test func testAgeIsShort() {
        #expect(ClipboardIslandText.age(now, now: now) == "now")
        #expect(ClipboardIslandText.age(now.addingTimeInterval(-59), now: now) == "now")
        #expect(ClipboardIslandText.age(now.addingTimeInterval(-120), now: now) == "2m")
        #expect(ClipboardIslandText.age(now.addingTimeInterval(-59 * 60), now: now) == "59m")
        #expect(ClipboardIslandText.age(now.addingTimeInterval(-3 * 3600), now: now) == "3h")
        #expect(ClipboardIslandText.age(now.addingTimeInterval(-4 * 86_400), now: now) == "4d")
        // A clock that ran slightly behind never shows a negative age.
        #expect(ClipboardIslandText.age(now.addingTimeInterval(30), now: now) == "now")
    }
}
