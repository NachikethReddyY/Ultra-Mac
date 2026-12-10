import Foundation
import Testing
@testable import UltraMacCore

@Suite struct CheckupSummaryTests {
    /// Same formatting as the summary, so the tests check the sizes, not the formatter.
    private func bytes(_ value: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: value)
    }

    private func result(_ summary: CheckupSummary, _ area: CleanerArea) -> AreaResult {
        summary.results.first { $0.area == area }!
    }

    // MARK: Groups

    @Test func everyCategoryIsInExactlyOneGroup() {
        let all = JunkGroup.allCases.flatMap(\.categories)
        #expect(all.count == JunkCategory.allCases.count)
        #expect(Set(all) == Set(JunkCategory.allCases))
        for group in JunkGroup.allCases {
            for category in group.categories {
                #expect(JunkGroup.group(of: category) == group)
            }
        }
    }

    @Test func groupSelectionNoneSomeAll() {
        let group = JunkGroup.packageManagers
        let nonEmpty: Set<JunkCategory> = [.npmCache, .pipCache, .gradleCache]
        #expect(group.selection(selected: [], nonEmpty: nonEmpty) == .none)
        #expect(group.selection(selected: [.npmCache], nonEmpty: nonEmpty) == .some)
        #expect(group.selection(selected: nonEmpty, nonEmpty: nonEmpty) == .all)
    }

    @Test func groupWithNoNonEmptyCategoriesIsNone() {
        #expect(JunkGroup.developer.selection(selected: [.xcodeArchives], nonEmpty: []) == .none)
        #expect(JunkGroup.developer.selection(selected: [.xcodeArchives], nonEmpty: [.userCaches]) == .none)
    }

    @Test func groupRiskIsTheHighestCategoryRisk() {
        #expect(JunkGroup.appJunk.risk == .safe)
        #expect(JunkGroup.downloads.risk == .caution)
        #expect(JunkGroup.developer.risk == .risky)
    }

    // MARK: Pages and areas

    @Test func pagesFollowTheSidebarOrder() {
        #expect(CleanerPage.allCases.count == 8)
        #expect(CleanerPage.allCases.first == .checkup)
        #expect(CleanerPage.allCases.last == .settings)
    }

    @Test func everyAreaIsItsPage() {
        #expect(CleanerArea.allCases.count == 5)
        for area in CleanerArea.allCases {
            #expect(area.page.area == area)
            #expect(area.page.title == area.title)
        }
        for page in CleanerPage.allCases {
            if let area = page.area {
                #expect(area.page == page)
            }
        }
        #expect(CleanerPage.checkup.area == nil)
        #expect(CleanerPage.diskAnalyzer.area == nil)
        #expect(CleanerPage.settings.area == nil)
    }

    // MARK: Summary

    @Test func emptyInputHasFiveCleanAreas() {
        let summary = CheckupSummary.make(CheckupInput())
        #expect(summary.results.map(\.area) == CleanerArea.allCases)
        #expect(summary.withFindings.isEmpty)
        #expect(summary.cleanAreas == CleanerArea.allCases)
        for item in summary.results {
            #expect(!item.hasFindings)
            #expect(item.headline == "")
            #expect(item.unit == "")
            #expect(item.detail == "Nothing to do")
        }
    }

    @Test func cleanupNeedsAtLeastOneMebibyte() {
        var input = CheckupInput()
        input.junkBytes = 1_048_575
        #expect(!result(.make(input), .cleanup).hasFindings)

        input.junkBytes = 1_048_576
        input.junkSafeBytes = 2_000_000_000
        let cleanup = result(.make(input), .cleanup)
        #expect(cleanup.hasFindings)
        #expect(cleanup.headline == bytes(1_048_576))
        #expect(cleanup.unit == "of junk")
        #expect(cleanup.detail == "\(bytes(2_000_000_000)) safe to remove")
    }

    @Test func protectionUsesSingularAndPlural() {
        var input = CheckupInput()
        input.findings = 1
        let single = result(.make(input), .protection)
        #expect(single.headline == "1")
        #expect(single.unit == "item worth a look")
        #expect(single.detail == "In login programs, extensions and apps")

        input.findings = 3
        let plural = result(.make(input), .protection)
        #expect(plural.headline == "3")
        #expect(plural.unit == "items worth a look")
    }

    @Test func protectionNamesLikelyAdware() {
        var input = CheckupInput()
        input.findings = 2
        input.likelyAdware = 1
        #expect(result(.make(input), .protection).detail == "1 likely adware")
    }

    @Test func performanceUsesSingularAndPlural() {
        var input = CheckupInput()
        #expect(!result(.make(input), .performance).hasFindings)

        input.tasks = 1
        let single = result(.make(input), .performance)
        #expect(single.headline == "1")
        #expect(single.unit == "task")
        #expect(single.detail == "Suggestions to keep your Mac running well")

        input.tasks = 4
        #expect(result(.make(input), .performance).unit == "tasks")
    }

    @Test func updatesNameUpToTwoApps() {
        var input = CheckupInput()
        input.updates = 1
        input.updateNames = ["Alpha"]
        let single = result(.make(input), .applications)
        #expect(single.headline == "1")
        #expect(single.unit == "update")
        #expect(single.detail == "Alpha")

        input.updates = 2
        input.updateNames = ["Alpha", "Beta"]
        let pair = result(.make(input), .applications)
        #expect(pair.unit == "updates")
        #expect(pair.detail == "Alpha, Beta")
    }

    @Test func updatesCountTheRestAfterTwoNames() {
        var input = CheckupInput()
        input.updates = 3
        input.updateNames = ["Alpha", "Beta", "Gamma"]
        #expect(result(.make(input), .applications).detail == "Alpha, Beta and 1 more")

        input.updates = 4
        input.updateNames = ["Alpha", "Beta", "Gamma", "Delta"]
        #expect(result(.make(input), .applications).detail == "Alpha, Beta and 2 more")
    }

    @Test func clutterCountsDuplicatesSimilarAndLargeOldFiles() {
        var input = CheckupInput()
        input.similarGroups = 1
        #expect(result(.make(input), .clutter).hasFindings)

        input = CheckupInput()
        input.duplicateGroups = 2
        input.duplicateBytes = 1_000_000_000
        input.largeOldCount = 3
        input.largeOldBytes = 500_000_000
        let clutter = result(.make(input), .clutter)
        #expect(clutter.hasFindings)
        #expect(clutter.headline == bytes(1_500_000_000))
        #expect(clutter.unit == "of clutter")
        #expect(clutter.detail == "2 duplicate sets, 3 large or old files")
    }

    @Test func withFindingsKeepsAreaOrder() {
        var input = CheckupInput()
        input.tasks = 1
        input.findings = 1
        let summary = CheckupSummary.make(input)
        #expect(summary.withFindings.map(\.area) == [.protection, .performance])
        #expect(summary.cleanAreas == [.cleanup, .applications, .clutter])
    }
}
