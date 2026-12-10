import Foundation
import Testing
@testable import UltraMacCore

/// Startup items and memory. Startup tests read only fake folders in a TempTree; memory tests are read-only.
@Suite struct CleanerSystemTests {
    private func writePlist(_ object: [String: Any], to url: URL) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: object, format: .xml, options: 0)
        try data.write(to: url)
    }

    @Test func startupListsValidPlistAndSkipsBrokenOne() throws {
        let t = try TempTree("startup")
        defer { t.remove() }
        let agents = try t.dir("agents")
        try writePlist([
            "Label": "com.x.agent",
            "ProgramArguments": ["/usr/bin/true"],
            "RunAtLoad": true,
        ], to: agents.appendingPathComponent("good.plist"))
        try t.text("agents/broken.plist", "this is not a property list")

        let items = StartupItems.list(roots: [(agents, .userAgent)])

        #expect(items.count == 1)
        let item = try #require(items.first)
        #expect(item.label == "com.x.agent")
        #expect(item.program == "/usr/bin/true")
        #expect(item.runsAtLoad)
        #expect(!item.isDisabled)
        #expect(!item.keepsAlive)
        #expect(item.scope == .userAgent)
    }

    @Test func startupReadsDisabledAndKeepAliveAndSortsByScope() throws {
        let t = try TempTree("startup-order")
        defer { t.remove() }
        let agents = try t.dir("agents")
        let daemons = try t.dir("daemons")
        try writePlist([
            "Label": "com.z.daemon",
            "Program": "/usr/local/bin/zd",
            "Disabled": true,
            "KeepAlive": ["SuccessfulExit": false],
        ], to: daemons.appendingPathComponent("zd.plist"))
        try writePlist([
            "Label": "com.a.agent",
            "ProgramArguments": ["/usr/bin/true", "--flag"],
            "KeepAlive": true,
        ], to: agents.appendingPathComponent("a.plist"))

        let items = StartupItems.list(roots: [(daemons, .systemDaemon), (agents, .userAgent)])

        #expect(items.map(\.scope) == [.userAgent, .systemDaemon])
        let agent = try #require(items.first)
        #expect(agent.program == "/usr/bin/true")
        #expect(agent.keepsAlive)
        let daemon = try #require(items.last)
        #expect(daemon.program == "/usr/local/bin/zd")
        #expect(daemon.isDisabled)
        #expect(daemon.keepsAlive)
    }

    @Test func startupSkipsMissingFoldersAndPlistsWithoutLabel() throws {
        let t = try TempTree("startup-missing")
        defer { t.remove() }
        let agents = try t.dir("agents")
        try writePlist(["ProgramArguments": ["/usr/bin/true"]], to: agents.appendingPathComponent("nolabel.plist"))
        let missing = t.url("does-not-exist")

        #expect(StartupItems.list(roots: [(missing, .allUsersAgent), (agents, .userAgent)]).isEmpty)
    }

    @Test func standardRootsPointAtLaunchdFolders() {
        let home = URL(fileURLWithPath: "/fake/home", isDirectory: true)
        let roots = StartupItems.standardRoots(home: home)

        #expect(roots.map(\.1) == [.userAgent, .allUsersAgent, .systemDaemon])
        #expect(roots[0].0.path == "/fake/home/Library/LaunchAgents")
        #expect(roots[1].0.path == "/Library/LaunchAgents")
        #expect(roots[2].0.path == "/Library/LaunchDaemons")
    }

    @Test func memorySnapshotIsConsistentWithTheMachine() throws {
        let snapshot = try #require(MemoryStatus.snapshot())

        #expect(snapshot.total == ProcessInfo.processInfo.physicalMemory)
        #expect(snapshot.used <= snapshot.total)
    }

    @Test func pressureLevelsMapToCases() {
        #expect(MemoryStatus.pressure(level: 1) == .normal)
        #expect(MemoryStatus.pressure(level: 2) == .warning)
        #expect(MemoryStatus.pressure(level: 4) == .critical)
        #expect(MemoryStatus.pressure(level: 3) == .unknown)
        #expect(MemoryStatus.pressure(level: 0) == .unknown)
    }

    @Test func topProcessesIsSortedAndLimited() {
        let top = MemoryStatus.topProcesses(limit: 5)

        #expect(top.count <= 5)
        #expect(top.map(\.footprint) == top.map(\.footprint).sorted(by: >))
    }

    @Test func topProcessesIncludesThisProcess() {
        let all = MemoryStatus.topProcesses(limit: 10_000)

        #expect(all.contains { $0.id == ProcessInfo.processInfo.processIdentifier })
    }
}
