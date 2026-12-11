import Foundation
import Testing
@testable import UltraMacCore

@Suite("Performance engine")
struct PerformanceTests {
    private func times(_ pid: Int32, _ ticks: UInt64, memory: UInt64 = 0) -> ProcessTimes {
        ProcessTimes(pid: pid, name: "p\(pid)", cpuTicks: ticks, footprint: memory)
    }

    private func activity(_ id: Int32, percent: Double, memory: UInt64 = 0) -> ProcessActivity {
        ProcessActivity(id: id, name: "p\(id)", cpuPercent: percent, memory: memory, bundleID: nil, isRegularApp: false)
    }

    // MARK: - CPU math

    @Test func cpuPercentUsesTimebaseAndElapsedTime() {
        let ticks: UInt64 = 1_000_000
        let result = ProcessSampler.activity(
            before: [times(7, 0)],
            after: [times(7, ticks)],
            elapsedNanos: 1_000_000_000,
            timebase: (numer: 125, denom: 3),
            apps: [:]
        )
        let expected = Double(ticks) * 125 / 3 / 1_000_000_000 * 100
        #expect(result.count == 1)
        #expect(abs(result[0].cpuPercent - expected) < 1e-9)
        #expect(abs(result[0].cpuPercent - 4.1666666) < 1e-4)
    }

    @Test func processMissingBeforeGetsZeroPercent() {
        let result = ProcessSampler.activity(
            before: [times(1, 0)],
            after: [times(2, 5_000_000_000, memory: 42)],
            elapsedNanos: 1_000_000_000,
            timebase: (numer: 1, denom: 1),
            apps: [:]
        )
        #expect(result[0].cpuPercent == 0)
        #expect(result[0].memory == 42)
    }

    @Test func appInfoIsAppliedByPid() {
        let result = ProcessSampler.activity(
            before: [times(9, 0)],
            after: [times(9, 100)],
            elapsedNanos: 1_000,
            timebase: (numer: 1, denom: 1),
            apps: [9: (bundleID: "com.example.app", isRegular: true)]
        )
        #expect(result[0].bundleID == "com.example.app")
        #expect(result[0].isRegularApp)
    }

    @Test func topSortsByCpuThenMemoryThenPidAndLimits() {
        let list = [
            activity(5, percent: 10, memory: 1),
            activity(3, percent: 50, memory: 1),
            activity(4, percent: 10, memory: 9),
            activity(2, percent: 10, memory: 9),
        ]
        let top = ProcessSampler.top(list, limit: 3)
        #expect(top.map(\.id) == [3, 2, 4])
        #expect(ProcessSampler.top(list, limit: 0).isEmpty)
        #expect(ProcessSampler.top(list, limit: 99).count == 4)
    }

    @Test func samplerContainsThisProcess() {
        let pid = ProcessInfo.processInfo.processIdentifier
        #expect(ProcessSampler.sample().contains { $0.pid == pid })
    }

    @Test func timebaseIsPositive() {
        let base = ProcessSampler.timebase()
        #expect(base.numer > 0 && base.denom > 0)
    }

    // MARK: - Uptime and updates

    @Test func uptimeIsPositive() {
        #expect(MaintenanceFacts.uptimeDays() > 0)
    }

    @Test func softwareUpdateCountIsReadFromPlist() throws {
        let tree = try TempTree("perf-plist")
        defer { tree.remove() }
        let withKey = tree.url("with.plist")
        let withoutKey = tree.url("without.plist")
        try PropertyListSerialization.data(fromPropertyList: ["LastRecommendedUpdatesAvailable": 2], format: .xml, options: 0)
            .write(to: withKey)
        try PropertyListSerialization.data(fromPropertyList: ["Other": 1], format: .xml, options: 0)
            .write(to: withoutKey)
        #expect(MaintenanceFacts.macOSUpdatesAvailable(plist: withKey) == 2)
        #expect(MaintenanceFacts.macOSUpdatesAvailable(plist: withoutKey) == nil)
        #expect(MaintenanceFacts.macOSUpdatesAvailable(plist: tree.url("missing.plist")) == nil)
    }

    // MARK: - Advisor rules

    private func facts(_ edit: (inout MaintenanceFacts) -> Void) -> MaintenanceFacts {
        var value = MaintenanceFacts()
        edit(&value)
        return value
    }

    private func ids(_ value: MaintenanceFacts) -> [String] {
        MaintenanceAdvisor.tasks(value).map(\.id)
    }

    @Test func macOSUpdatesRuleAtZeroAndOne() {
        #expect(!ids(facts { _ in }).contains("macosUpdates"))
        #expect(!ids(facts { $0.macOSUpdatesAvailable = 0 }).contains("macosUpdates"))
        #expect(ids(facts { $0.macOSUpdatesAvailable = 1 }).contains("macosUpdates"))
    }

    @Test func fullDiskAccessRule() {
        #expect(!ids(facts { $0.hasFullDiskAccess = true }).contains("fullDiskAccess"))
        #expect(ids(facts { $0.hasFullDiskAccess = false }).contains("fullDiskAccess"))
    }

    @Test func lowDiskRuleAtTenPercentAndTwentyGigabytes() {
        let total: Int64 = 500_000_000_000          // total / 10 = 50 GB
        #expect(!ids(facts { $0.totalBytes = total; $0.freeBytes = 50_000_000_000 }).contains("lowDisk"))
        #expect(ids(facts { $0.totalBytes = total; $0.freeBytes = 50_000_000_000 - 1 }).contains("lowDisk"))
        // 20 GB free of 500 GB is under 10 %, so it still warns.
        #expect(ids(facts { $0.totalBytes = total; $0.freeBytes = 20_000_000_000 }).contains("lowDisk"))
        // Small disk: the 20 GB floor applies even above 10 % free.
        let small: Int64 = 100_000_000_000          // total / 10 = 10 GB, floor 20 GB
        #expect(ids(facts { $0.totalBytes = small; $0.freeBytes = 19_000_000_000 }).contains("lowDisk"))
        #expect(!ids(facts { $0.freeBytes = 1 }).contains("lowDisk"))   // total 0: never
    }

    @Test func memoryRuleOnPressureOrSwap() {
        #expect(!ids(facts { $0.pressure = .normal }).contains("memory"))
        #expect(!ids(facts { $0.pressure = .unknown }).contains("memory"))
        #expect(ids(facts { $0.pressure = .warning }).contains("memory"))
        #expect(ids(facts { $0.pressure = .critical }).contains("memory"))
        #expect(!ids(facts { $0.swapUsed = 2_147_483_648 }).contains("memory"))
        #expect(ids(facts { $0.swapUsed = 2_147_483_649 }).contains("memory"))
    }

    @Test func busyAppsRuleAndTitles() throws {
        #expect(!ids(facts { _ in }).contains("busyApps"))
        let one = try #require(MaintenanceAdvisor.tasks(facts { $0.busyApps = ["Xcode"] }).first { $0.id == "busyApps" })
        #expect(one.title == "Xcode Is Very Busy")
        let two = try #require(MaintenanceAdvisor.tasks(facts { $0.busyApps = ["A", "B"] }).first { $0.id == "busyApps" })
        #expect(two.title == "2 Apps Are Very Busy")
    }

    @Test func trashRuleAtOneGibibyte() {
        #expect(!ids(facts { $0.trashBytes = 1_073_741_823 }).contains("trash"))
        #expect(ids(facts { $0.trashBytes = 1_073_741_824 }).contains("trash"))
    }

    @Test func startupRuleAtTenItems() {
        #expect(!ids(facts { $0.enabledStartupItems = 9 }).contains("startup"))
        #expect(ids(facts { $0.enabledStartupItems = 10 }).contains("startup"))
    }

    @Test func restartRuleAtSevenDays() {
        #expect(!ids(facts { $0.uptimeDays = 6.99 }).contains("restart"))
        #expect(ids(facts { $0.uptimeDays = 7 }).contains("restart"))
        let task = MaintenanceAdvisor.tasks(facts { $0.uptimeDays = 9.5 }).first { $0.id == "restart" }
        #expect(task?.action == .info)
        #expect(task?.actionTitle == nil)
    }

    @Test func allRulesFireInFixedOrder() {
        let all = facts {
            $0.macOSUpdatesAvailable = 3
            $0.hasFullDiskAccess = false
            $0.totalBytes = 500_000_000_000
            $0.freeBytes = 1_000_000_000
            $0.pressure = .critical
            $0.busyApps = ["Xcode"]
            $0.trashBytes = 2_000_000_000
            $0.enabledStartupItems = 12
            $0.uptimeDays = 30
        }
        #expect(ids(all) == ["macosUpdates", "fullDiskAccess", "lowDisk", "memory", "busyApps", "trash", "startup", "restart"])
    }

    @MainActor @Test func quitIgnoresUnknownPid() {
        let store = PerformanceStore(home: FileManager.default.temporaryDirectory)
        #expect(store.quit(pid: Int32.max) == false)
    }
}
