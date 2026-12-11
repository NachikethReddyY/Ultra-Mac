import Testing
@testable import UltraMacCore

@Suite @MainActor struct CleanerIntegrationTests {
    @Test func defaultOptimisersCoverEveryFileCategoryButOther() {
        let covered = Set(BatchOptimisers.standard().flatMap(\.categories))
        for category in FileCategory.allCases where category != .other {
            #expect(covered.contains(category), "no optimiser handles \(category.rawValue)")
        }
    }

    @Test func cleanerModuleHasOnlyTheScanAction() {
        #expect(CleanerModule().actions.map(\.id) == ["cleaner.scan"])
    }

    @Test func optimiserSummaryStillSaysItShowsWhatItSaved() throws {
        let optimiser = try #require(ModuleCatalog.entry(id: "optimiser"))
        #expect(optimiser.summary.contains("shows what it saved"))
    }
}
