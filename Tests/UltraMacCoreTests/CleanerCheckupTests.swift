import Foundation
import Testing
@testable import UltraMacCore

/// No app is open in these tests.
private struct CheckupRunning: RunningAppChecking {
    func isRunning(bundleID: String) -> Bool { false }
}

/// Full Disk Access is off in these tests.
private struct CheckupPermission: PermissionChecking {
    func isGranted(_ kind: PermissionKind) -> Bool { false }
}

/// Every test app looks developer-signed, so only the fake proxy produces a protection finding.
private struct CheckupSignatures: SignatureReading {
    func read(_ url: URL) -> SignatureInfo {
        SignatureInfo(status: .developerID(team: "TESTTEAM"), isNotarized: true, isQuarantined: false)
    }
}

/// A fake home with a cache, a log folder and one app bundle. Every store is built on temp paths,
/// so no test reads the real home, `/Applications` or the network.
@MainActor
private struct CheckupFixture {
    let tree: TempTree
    let suite: String
    let defaults: UserDefaults

    init(_ label: String) throws {
        tree = try TempTree(label)
        suite = "ultramac.test.\(UUID().uuidString)"
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    func writeApp() throws {
        try tree.text("Applications/Fake.app/Contents/Info.plist", """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
        <key>CFBundleIdentifier</key><string>com.example.fake</string>
        <key>CFBundleName</key><string>Fake</string>
        <key>CFBundleShortVersionString</key><string>1.0</string>
        </dict></plist>
        """)
    }

    /// `proxy` is the only source of protection findings: a configured proxy is "worth a look".
    func service(proxy: ProxySettings = ProxySettings()) -> CleanerService {
        CleanerService(
            home: tree.root,
            defaults: defaults,
            trasher: FolderTrasher(folder: tree.url("trash")),
            running: CheckupRunning(),
            log: OperationLog(url: tree.url("logs/ops.log")),
            reportsURL: tree.url("reports/reports.json"),
            permission: CheckupPermission(),
            appRoots: [tree.url("Applications")],
            protection: ProtectionStore(
                home: tree.root, signatures: CheckupSignatures(), startupRoots: [], policyPlists: [],
                proxies: { proxy }, xprotectBundle: tree.url("XProtect.bundle")),
            performance: PerformanceStore(home: tree.root, startupRoots: []),
            updates: UpdatesStore(checker: UpdateChecker(transport: { _ in throw URLError(.notConnectedToInternet) }))
        )
    }

    func cleanUp() {
        tree.remove()
        defaults.removePersistentDomain(forName: suite)
    }
}

private func isFinished(_ phase: CleanerService.Phase) -> Bool {
    if case .finished = phase { return true }
    return false
}

/// Polls until `condition` holds, for up to `seconds`.
@MainActor
private func waitUntil(seconds: Int = 10, _ condition: () -> Bool) async throws {
    for _ in 0..<(seconds * 50) {
        if condition() { return }
        try await Task.sleep(for: .milliseconds(20))
    }
    Issue.record("Timed out waiting for a checkup step to finish")
}

private let proxyFindingID = "networkProxy:127.0.0.1:8080"

@Suite(.serialized) @MainActor
struct CleanerCheckupTests {
    @Test func settingsSavedBeforeTheRedesignKeepTheirValues() throws {
        let legacy = Data("""
        {"ignoredPaths":["/Users/example/Keep"],"selectedCategories":["userCaches"],"largeFileMinMB":250,
         "oldFileDays":90,"duplicateRoots":[],"duplicateMinKB":100,"findSimilarImages":false,"matchTier":"enhanced"}
        """.utf8)

        let settings = try JSONDecoder().decode(CleanerSettings.self, from: legacy)

        #expect(settings.ignoredPaths == ["/Users/example/Keep"])
        #expect(settings.largeFileMinMB == 250)
        #expect(settings.findSimilarImages == false)
        #expect(settings.matchTier == .enhanced)
        #expect(settings.checkUpdatesOnline == true)
        #expect(settings.ignoredFindingIDs.isEmpty)
    }

    @Test func serviceLoadsSettingsSavedBeforeTheRedesign() throws {
        let fixture = try CheckupFixture("checkup-legacy")
        defer { fixture.cleanUp() }
        let legacy = Data(#"{"ignoredPaths":["/Users/example/Keep"],"largeFileMinMB":250}"#.utf8)
        fixture.defaults.set(legacy, forKey: CleanerSettings.key)

        let service = fixture.service()

        #expect(service.settings.ignoredPaths == ["/Users/example/Keep"])
        #expect(service.settings.checkUpdatesOnline == true)
    }

    @Test func runCheckupFinishesAndShowsJunkInTheSummary() async throws {
        let fixture = try CheckupFixture("checkup-run")
        defer { fixture.cleanUp() }
        try fixture.tree.file("Library/Caches/com.example.app/data.bin", bytes: 2 * 1024 * 1024)
        try fixture.writeApp()
        let service = fixture.service(proxy: ProxySettings(httpProxy: "127.0.0.1:8080"))

        service.runCheckup()
        #expect(service.checkupPhase.runningMessage != nil)
        try await waitUntil(seconds: 20) { isFinished(service.checkupPhase) }

        #expect(service.checkupProgress == 1)
        #expect(service.checkupSummary.results.count == 5)
        let cleanup = try #require(service.checkupSummary.results.first { $0.area == .cleanup })
        #expect(cleanup.hasFindings)
        #expect(service.apps.contains { $0.bundleID == "com.example.fake" })
        #expect(service.protectionFindings.contains { $0.id == proxyFindingID })
        #expect(service.updates.results.count == 1)
    }

    @Test func scanProtectionLoadsStaleAppsFirstThenScans() async throws {
        let fixture = try CheckupFixture("checkup-protection")
        defer { fixture.cleanUp() }
        try fixture.writeApp()
        let service = fixture.service(proxy: ProxySettings(httpProxy: "127.0.0.1:8080"))

        service.scanProtection()
        #expect(service.apps.isEmpty)
        try await waitUntil { isFinished(service.protection.phase) }

        #expect(service.apps.contains { $0.bundleID == "com.example.fake" })
        #expect(service.protectionFindings.contains { $0.id == proxyFindingID })
    }

    @Test func cancelDropsAPendingProtectionCheck() async throws {
        let fixture = try CheckupFixture("checkup-cancel")
        defer { fixture.cleanUp() }
        try fixture.writeApp()
        let service = fixture.service(proxy: ProxySettings(httpProxy: "127.0.0.1:8080"))

        service.scanProtection()
        service.cancel()
        try await Task.sleep(for: .milliseconds(500))

        #expect(service.protection.phase == .idle)
        #expect(service.protectionFindings.isEmpty)
    }

    @Test func ignoredFindingIsHiddenFromFindingsAndSummaryUntilUnignored() async throws {
        let fixture = try CheckupFixture("checkup-ignore")
        defer { fixture.cleanUp() }
        try fixture.writeApp()
        let service = fixture.service(proxy: ProxySettings(httpProxy: "127.0.0.1:8080"))
        service.scanProtection()
        try await waitUntil { isFinished(service.protection.phase) }
        #expect(service.checkupInput.findings == 1)

        service.ignoreFinding(proxyFindingID)

        #expect(service.protectionFindings.isEmpty)
        #expect(service.checkupInput.findings == 0)
        let protection = try #require(service.checkupSummary.results.first { $0.area == .protection })
        #expect(!protection.hasFindings)

        service.unignoreFinding(proxyFindingID)
        #expect(service.protectionFindings.count == 1)
    }

    @Test func setGroupTicksEveryCategoryOfTheGroup() async throws {
        let fixture = try CheckupFixture("checkup-groups")
        defer { fixture.cleanUp() }
        try fixture.tree.file("Library/Caches/com.example.app/data.bin", bytes: 64 * 1024)
        try fixture.tree.text("Library/Logs/Example/app.log", "log line")
        let service = fixture.service()
        service.scanJunk(force: true)
        try await waitUntil { isFinished(service.junkPhase) }
        #expect(service.nonEmptyCategories.isSuperset(of: [.userCaches, .userLogs]))

        service.setGroup(.appJunk, selected: false)
        #expect(service.groupSelection(.appJunk) == GroupSelection.none)

        service.setGroup(.appJunk, selected: true)
        #expect(service.groupSelection(.appJunk) == GroupSelection.all)
        #expect(service.settings.selectedCategories.isSuperset(of: JunkGroup.appJunk.categories))

        service.setCategory(.userLogs, selected: false)
        #expect(service.groupSelection(.appJunk) == GroupSelection.some)
    }
}
