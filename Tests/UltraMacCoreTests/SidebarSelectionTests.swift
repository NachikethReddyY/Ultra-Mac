import Testing
@testable import UltraMacCore

struct SidebarSelectionTests {
    @Test func testMissingSelectionShowsFeatures() {
        #expect(SidebarItem.resolved(nil, installedIDs: []) == .features)
        #expect(SidebarItem.resolved(nil, installedIDs: ["poke"]) == .features)
    }

    @Test func testInstalledModuleKeepsItsSelection() {
        #expect(SidebarItem.resolved(.module("poke"), installedIDs: ["poke"]) == .module("poke"))
    }

    @Test func testRemovedModuleFallsBackToFeatures() {
        #expect(SidebarItem.resolved(.module("poke"), installedIDs: []) == .features)
        #expect(SidebarItem.resolved(.module("poke"), installedIDs: ["hello"]) == .features)
    }

    @Test func testDictationIsAFeatureLikeAnyOther() {
        #expect(SidebarItem.resolved(.module("dictation"), installedIDs: ["dictation"]) == .module("dictation"))
        #expect(SidebarItem.resolved(.module("dictation"), installedIDs: ["poke"]) == .features)
    }

    @Test func testCleanerModuleOpensCheckup() {
        #expect(SidebarItem.resolved(.module("cleaner"), installedIDs: ["cleaner"]) == .cleaner(.checkup))
    }

    @Test func testUninstalledCleanerModuleFallsBackToFeatures() {
        #expect(SidebarItem.resolved(.module("cleaner"), installedIDs: []) == .features)
    }

    @Test func testCleanerPageKeepsItsSelectionWhenInstalled() {
        #expect(SidebarItem.resolved(.cleaner(.performance), installedIDs: ["cleaner"]) == .cleaner(.performance))
    }

    @Test func testCleanerPageFallsBackToFeaturesWhenNotInstalled() {
        #expect(SidebarItem.resolved(.cleaner(.performance), installedIDs: ["poke"]) == .features)
    }
}
