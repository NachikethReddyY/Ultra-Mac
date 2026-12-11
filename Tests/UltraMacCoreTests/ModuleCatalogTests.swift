import Foundation
import Testing
@testable import UltraMacCore

@MainActor
struct ModuleCatalogTests {
    @Test func testIDsAreUnique() {
        let ids = ModuleCatalog.all.map(\.id)
        #expect(Set(ids).count == ids.count)
    }

    @Test func testContainsPokeAndHyperButNotHello() {
        let ids = ModuleCatalog.all.map(\.id)
        #expect(ids.contains("poke"))
        #expect(ids.contains("hyper"))
        #expect(!ids.contains("hello"))
        #expect(ModuleCatalog.entry(id: "hello") == nil)
    }

    @Test func testEveryEntryBuildsAModule() {
        for entry in ModuleCatalog.all {
            let module = entry.makeModule()
            #expect(module.id == entry.id)
            #expect(!module.name.isEmpty)
            #expect(!module.symbol.isEmpty)
            #expect(!entry.summary.isEmpty)
            #expect(!entry.name.isEmpty)
        }
    }

    @Test func testHyperEntryBuildsHyperKeyModule() throws {
        let entry = try #require(ModuleCatalog.entry(id: "hyper"))
        let module = try #require(entry.makeModule() as? HyperKeyModule)
        #expect(module.id == "hyper")
        #expect(module.name == "Hyper Key")
        #expect(module.symbol == "keyboard")
        #expect(module.summary == "Turn one key into ⌃⌥⇧⌘ for shortcuts")
        #expect(module.category == .keyboard)
        #expect(entry.category == .keyboard)
        #expect(!entry.enabledByDefault)
    }

    @Test func testWritingEntryBuildsWritingModule() throws {
        let entry = try #require(ModuleCatalog.entry(id: "writing"))
        let module = try #require(entry.makeModule() as? WritingModule)
        #expect(module.id == "writing")
        #expect(module.name == "Spelling & Grammar")
        #expect(module.symbol == "textformat.abc.dottedunderline")
        #expect(module.summary == WritingModule.summaryText)
        #expect(entry.summary == WritingModule.summaryText)
        #expect(entry.category == .keyboard)
        #expect(!entry.enabledByDefault)
    }

    @Test func testEntryCategoryMatchesModuleCategory() {
        for entry in ModuleCatalog.all {
            #expect(entry.makeModule().category == entry.category, "\(entry.id)")
        }
        #expect(ModuleCatalog.entry(id: "poke")?.category == .pointer)
    }

    @Test func testGroupedEmptyQueryReturnsEverythingInCategoryOrder() {
        let groups = ModuleCatalog.grouped(matching: "")
        #expect(groups.map(\.0) == [.voice, .keyboard, .pointer, .fun, .files])
        #expect(groups.flatMap { $0.1.map(\.id) } == ["dictation", "hyper", "emoji", "writing", "poke", "clipboard", "screenshot", "wallpaper", "lid-fold", "island", "optimiser", "cleaner"])
        #expect(ModuleCatalog.grouped(matching: "   ").count == 5)
    }

    @Test func testGroupedMatchesNameCaseInsensitivelyAndTrimmed() {
        let groups = ModuleCatalog.grouped(matching: "  POKE ")
        #expect(groups.map(\.0) == [.pointer])
        #expect(groups.first?.1.map(\.id) == ["poke"])
    }

    @Test func testGroupedMatchesSummary() {
        let groups = ModuleCatalog.grouped(matching: "⌃⌥⇧⌘")
        #expect(groups.map(\.0) == [.keyboard])
        #expect(groups.first?.1.map(\.id) == ["hyper"])
    }

    @Test func testGroupedNoMatchDropsEveryGroup() {
        #expect(ModuleCatalog.grouped(matching: "zzz-no-such-feature").isEmpty)
    }

    @Test func testCategoryTitlesAndOrder() {
        #expect(ModuleCategory.allCases == [.voice, .keyboard, .pointer, .fun, .files])
        #expect(ModuleCategory.files.title == "Files")
        #expect(ModuleCategory.keyboard.title == "Keyboard")
        #expect(ModuleCategory.pointer.title == "Pointer")
        #expect(ModuleCategory.fun.title == "Fun")
    }

    @Test func testGroupedSkipsEmptyCategories() {
        // "poke" matches only the Pointer entry, so the Fun group must not appear.
        let groups = ModuleCatalog.grouped(matching: "poke")
        #expect(!groups.contains { $0.0 == .fun })
    }

    @Test func testPokeEntryBuildsPokeModule() throws {
        let entry = try #require(ModuleCatalog.entry(id: "poke"))
        #expect(entry.makeModule() is PokeModule)
        #expect(entry.enabledByDefault)
    }

    @Test func testPokeFactoryAcceptsCursorHider() throws {
        let entry = try #require(ModuleCatalog.entry(id: "poke"))
        let hider = FakeCursorHider()
        let module = try #require(entry.makeModule(cursorHider: hider) as? PokeModule)
        #expect(module.id == "poke")
    }

    @Test func testSummariesDescribeThePresentFeatures() throws {
        let screenshots = try #require(ModuleCatalog.entry(id: "screenshot"))
        #expect(screenshots.summary.contains("style with backgrounds and frames"))
        #expect(screenshots.summary.contains("copy text or QR codes"))

        let clipboard = try #require(ModuleCatalog.entry(id: "clipboard"))
        #expect(clipboard.summary.contains("Preview"))
        #expect(clipboard.summary.contains("plain text"))

        let optimiser = try #require(ModuleCatalog.entry(id: "optimiser"))
        #expect(optimiser.summary.contains("shows what it saved"))
    }

    @Test func testUnknownIDReturnsNil() {
        #expect(ModuleCatalog.entry(id: "nope") == nil)
    }
}

@MainActor
private final class FakeCursorHider: CursorHiding {
    func hide() {}
    func show() {}
}
