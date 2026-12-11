import AppKit
import Foundation
import Observation

/// Shared state for every Cleaner page. Scans run detached and assign their results on the main actor.
/// Removal and undo go through `DeletionEngine`, the only deleter.
@MainActor @Observable
public final class CleanerService {
    public static let shared = CleanerService()

    public enum Phase: Equatable, Sendable {
        case idle
        case working(String)
        case finished(Date)
    }

    private enum Kind: Hashable, Sendable {
        case junk, files, apps, space
    }

    /// A scan of the same kind finished this recently is not repeated unless forced.
    private static let freshSeconds: TimeInterval = 120
    private static let reportLimit = 20

    public var section: CleanerSection = .overview
    public private(set) var settings: CleanerSettings
    public private(set) var hasFullDiskAccess: Bool

    // Overview (junk)
    public private(set) var junkPhase: Phase = .idle
    public private(set) var junk: [JunkCategory: [CleanableItem]] = [:]
    public private(set) var unreadableCategories: Set<JunkCategory> = []
    /// Items the user unticked in review.
    public var excludedItemIDs: Set<UUID> = []

    // Files
    public private(set) var filesPhase: Phase = .idle
    public private(set) var largeOld: [CleanableItem] = []
    public private(set) var duplicates: [DuplicateGroup] = []
    public private(set) var similar: [SimilarGroup] = []
    /// Ticked by the user only (or by `selectAllButNewest`). Never filled by a scan.
    public var selectedFileIDs: Set<UUID> = []

    // Apps
    public private(set) var appsPhase: Phase = .idle
    public private(set) var apps: [InstalledApp] = []
    public private(set) var orphans: [CleanableItem] = []

    // Space
    public private(set) var spacePhase: Phase = .idle
    public private(set) var space: SpaceNode?
    public private(set) var volume: VolumeSpace?

    // System
    public private(set) var startupItems: [StartupItem] = []
    public private(set) var memory: MemorySnapshot?
    public private(set) var processes: [ProcessMemory] = []

    /// Newest first, at most 20, saved to `reportsURL`.
    public private(set) var reports: [DeletionReport] = []
    public private(set) var lastError: String?

    // Checkup and areas
    public let protection: ProtectionStore
    public let performance: PerformanceStore
    public let updates: UpdatesStore
    public private(set) var checkupStarted: Date?
    /// True after Stop, until the next checkup starts. Results shown after it are partial.
    public private(set) var checkupStopped = false
    public private(set) var diskTarget: DiskTarget = .home

    private let home: URL
    private let defaults: UserDefaults
    private let trasher: any Trashing
    private let running: any RunningAppChecking
    private let log: OperationLog?
    private let reportsURL: URL
    private let permission: any PermissionChecking
    private let appRootsOverride: [URL]?

    @ObservationIgnored private var tokens: [Kind: UUID] = [:]
    @ObservationIgnored private var tasks: [Kind: Task<Void, Never>] = [:]
    @ObservationIgnored private var lastFinished: [Kind: Date] = [:]
    /// Set by a check that needs fresh apps: the next `applyApps` runs it with the loaded apps.
    @ObservationIgnored private var pendingProtection = false
    @ObservationIgnored private var pendingUpdates = false
    @ObservationIgnored private var pendingUpdatesForce = false

    public init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        defaults: UserDefaults = .standard,
        trasher: any Trashing = SystemTrasher(),
        running: any RunningAppChecking = WorkspaceRunningApps(),
        log: OperationLog? = OperationLog(),
        reportsURL: URL = CleanerService.defaultReportsURL,
        permission: any PermissionChecking = SystemPermissionChecker(),
        appRoots: [URL]? = nil,
        protection: ProtectionStore? = nil,
        performance: PerformanceStore? = nil,
        updates: UpdatesStore? = nil
    ) {
        self.home = home
        self.defaults = defaults
        self.trasher = trasher
        self.running = running
        self.log = log
        self.reportsURL = reportsURL
        self.permission = permission
        self.appRootsOverride = appRoots
        self.settings = Self.loadSettings(defaults)
        self.hasFullDiskAccess = permission.isGranted(.fullDiskAccess)
        self.reports = Self.loadReports(reportsURL)
        self.protection = protection ?? ProtectionStore(home: home)
        self.performance = performance ?? PerformanceStore(home: home, startupRoots: nil)
        self.updates = updates ?? UpdatesStore()
    }

    /// `Application Support/FunMac/Cleaner/reports.json`.
    public static var defaultReportsURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("FunMac/Cleaner/reports.json")
    }

    public var policy: CleanerPathPolicy {
        CleanerPathPolicy(
            home: home,
            appRoots: appRootsOverride ?? AppInventory.standardRoots(home: home),
            scanRoots: [home],
            duplicateRoots: duplicateRootURLs,
            ignored: settings.ignoredPaths.map { URL(fileURLWithPath: $0) }
        )
    }

    public func refreshPermission() {
        hasFullDiskAccess = permission.isGranted(.fullDiskAccess)
    }

    // MARK: - Junk

    /// Skips the scan when the last one finished under 120 s ago, unless `force`.
    public func scanJunk(force: Bool = false) {
        guard force || !isFresh(.junk) else { return }
        let token = begin(.junk, "Looking at junk…")
        let home = home
        tasks[.junk] = Task.detached(priority: .userInitiated) { [owner = self] in
            let result = await JunkScanner(home: home).scan(
                categories: Set(JunkCategory.allCases), sizer: DirectorySizer(),
                progress: { category in owner.post(.junk, token, "Looking at \(category.title)…") })
            guard !Task.isCancelled else { return }
            await MainActor.run { owner.applyJunk(result, token: token) }
        }
    }

    public func cancel() {
        pendingProtection = false
        pendingUpdates = false
        for kind in [Kind.junk, .files, .apps, .space] {
            tasks[kind]?.cancel()
            tasks[kind] = nil
            tokens[kind] = nil
            setPhase(kind, lastFinished[kind].map { .finished($0) } ?? .idle)
        }
    }

    public func items(in category: JunkCategory) -> [CleanableItem] {
        junk[category] ?? []
    }

    public func bytes(in category: JunkCategory) -> Int64 {
        items(in: category).reduce(0) { $0 + $1.allocatedBytes }
    }

    public func isCategorySelected(_ category: JunkCategory) -> Bool {
        settings.selectedCategories.contains(category)
    }

    public func setCategory(_ category: JunkCategory, selected: Bool) {
        updateSettings { settings in
            if selected {
                settings.selectedCategories.insert(category)
            } else {
                settings.selectedCategories.remove(category)
            }
        }
    }

    /// Selected categories except `.trash`, minus excluded items.
    public var junkReviewItems: [CleanableItem] {
        JunkCategory.allCases
            .filter { $0 != .trash && isCategorySelected($0) }
            .flatMap { items(in: $0) }
            .filter { !excludedItemIDs.contains($0.id) }
    }

    public var trashItems: [CleanableItem] {
        items(in: .trash)
    }

    // MARK: - Files

    public func scanFiles(force: Bool = false) {
        guard force || !isFresh(.files) else { return }
        let token = begin(.files, "Looking at large and old files…")
        let current = settings
        let home = home
        let roots = duplicateRootURLs
        let library = home.appendingPathComponent("Library", isDirectory: true)
        tasks[.files] = Task.detached(priority: .userInitiated) { [owner = self] in
            let options = LargeOldOptions(
                roots: [home],
                minLargeBytes: Int64(current.largeFileMinMB) * 1024 * 1024,
                oldAfterDays: current.oldFileDays,
                excluded: [library])
            let large = await LargeOldFinder().find(
                options, sizer: DirectorySizer(),
                progress: { count in owner.post(.files, token, "Checked \(count) files…") })
            guard !Task.isCancelled else { return }

            let groups = (try? await DuplicateFinder(minBytes: Int64(current.duplicateMinKB) * 1024).find(
                in: roots, sizer: DirectorySizer(),
                progress: { message in owner.post(.files, token, message) })) ?? []
            guard !Task.isCancelled else { return }

            var similarGroups: [SimilarGroup] = []
            if current.findSimilarImages {
                let duplicatePaths = Set(groups.flatMap { $0.items.map { $0.url.path } })
                similarGroups = (try? await SimilarImageFinder().find(
                    in: roots, excludingPaths: duplicatePaths, sizer: DirectorySizer(),
                    progress: { count in owner.post(.files, token, "Checked \(count) images…") })) ?? []
            }
            guard !Task.isCancelled else { return }
            await MainActor.run {
                owner.applyFiles(large: large, duplicates: groups, similar: similarGroups, token: token)
            }
        }
    }

    /// Selects every item of the group except the one with the newest modification date.
    public func selectAllButNewest(_ group: DuplicateGroup) {
        let newest = group.items.max { $0.snapshot.modified < $1.snapshot.modified }
        selectedFileIDs.formUnion(group.items.filter { $0.id != newest?.id }.map(\.id))
    }

    public var selectedFileItems: [CleanableItem] {
        let all = largeOld + duplicates.flatMap(\.items) + similar.flatMap(\.items)
        return all.filter { selectedFileIDs.contains($0.id) }
    }

    // MARK: - Apps

    public func loadApps(force: Bool = false) {
        guard force || !isFresh(.apps) else { return }
        let token = begin(.apps, "Looking at installed apps…")
        let roots = appRootsOverride ?? AppInventory.standardRoots(home: home)
        let home = home
        tasks[.apps] = Task.detached(priority: .userInitiated) { [owner = self] in
            let installed = await AppInventory(roots: roots).apps(sizer: DirectorySizer())
            guard !Task.isCancelled else { return }
            owner.post(.apps, token, "Looking for leftovers of removed apps…")
            let openBundles = await MainActor.run {
                NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
            }
            let known = Set(installed.map(\.bundleID)).union(openBundles)
            let found = await LeftoverScanner(home: home).orphans(knownBundleIDs: known, sizer: DirectorySizer())
            guard !Task.isCancelled else { return }
            await MainActor.run { owner.applyApps(installed, orphans: found, token: token) }
        }
    }

    public func plan(for app: InstalledApp) async -> UninstallPlan {
        await UninstallPlanner(home: home).plan(for: app, tier: settings.matchTier, sizer: DirectorySizer())
    }

    // MARK: - Space

    public func scanSpace(root: URL) {
        let token = begin(.space, "Counting \(CleanerPath.display(root))…")
        volume = VolumeSpace.read(for: root)
        tasks[.space] = Task.detached(priority: .utility) { [owner = self] in
            do {
                let node = try await SpaceScanner().scan(root, progress: { bytes in
                    let text = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
                    owner.post(.space, token, "Counted \(text)…")
                })
                guard !Task.isCancelled else { return }
                await MainActor.run { owner.applySpace(node, token: token) }
            } catch {
                await MainActor.run { owner.failSpace(token: token) }
            }
        }
    }

    // MARK: - System

    /// Startup items, memory and top processes. Read-only; nothing is loaded, stopped or changed.
    public func refreshSystem() {
        let home = home
        Task.detached(priority: .utility) { [owner = self] in
            let items = StartupItems.list(roots: StartupItems.standardRoots(home: home))
            let snapshot = MemoryStatus.snapshot()
            let top = MemoryStatus.topProcesses(limit: 10)
            await MainActor.run {
                owner.startupItems = items
                owner.memory = snapshot
                owner.processes = top
            }
        }
    }

    // MARK: - Removing

    /// Moves the items to the Trash (or removes them permanently when they are already there).
    /// A dry run returns what would happen and changes nothing.
    @discardableResult
    public func remove(_ items: [CleanableItem], mode: DeletionMode, dryRun: Bool) async -> DeletionReport {
        let engine = makeEngine()
        let report = await Task.detached(priority: .userInitiated) {
            engine.delete(items, mode: mode, dryRun: dryRun)
        }.value
        guard !dryRun else { return report }
        let removedIDs = Set(report.removed.map(\.id))
        let removedItems = items.filter { removedIDs.contains($0.id) }
        applyRemoval(removedItems, removedIDs: removedIDs)
        reports.insert(report, at: 0)
        if reports.count > Self.reportLimit {
            reports.removeLast(reports.count - Self.reportLimit)
        }
        saveReports()
        CleanerIsland.announce(report)
        return report
    }

    /// Moves trashed items back. Returns how many came back. A report is dropped once nothing in it is left to undo.
    @discardableResult
    public func undo(_ report: DeletionReport) async -> Int {
        let engine = makeEngine()
        let outcome = await Task.detached(priority: .userInitiated) {
            engine.undo(report)
        }.value
        let restoredIDs = Set(outcome.restored.map(\.id))
        if let index = reports.firstIndex(where: { $0.id == report.id }) {
            if outcome.failed.isEmpty {
                reports.remove(at: index)
            } else {
                reports[index].removed.removeAll { restoredIDs.contains($0.id) }
            }
            saveReports()
        }
        if let first = outcome.failed.first {
            let why = first.detail.isEmpty ? first.reason.message : first.detail
            lastError = "\(outcome.failed.count) item(s) could not go back. \(why)"
        } else {
            lastError = nil
        }
        return outcome.restored.count
    }

    // MARK: - Settings

    public func updateSettings(_ change: (inout CleanerSettings) -> Void) {
        var updated = settings
        change(&updated)
        settings = updated
        if let data = try? JSONEncoder().encode(updated) {
            defaults.set(data, forKey: CleanerSettings.key)
        }
    }

    public func ignore(_ url: URL) {
        let path = CleanerPath.canonical(url)?.path ?? url.standardizedFileURL.path
        updateSettings { settings in
            if !settings.ignoredPaths.contains(path) {
                settings.ignoredPaths.append(path)
            }
        }
    }

    public func unignore(_ path: String) {
        updateSettings { $0.ignoredPaths.removeAll { $0 == path } }
    }

    // MARK: - Checkup and areas

    /// Junk, large and old files, apps (then protection and updates) and performance, all at once.
    public func runCheckup() {
        checkupStarted = Date()
        checkupStopped = false
        scanJunk(force: true)
        scanFiles(force: true)
        pendingProtection = true
        pendingUpdates = true
        pendingUpdatesForce = false
        loadApps(force: true)
        refreshPerformance()
    }

    public func cancelCheckup() {
        checkupStopped = true
        cancel()
        protection.cancel()
        updates.cancel()
    }

    public var checkupPhase: Phase {
        guard let started = checkupStarted else { return .idle }
        if let message = CleanerArea.allCases.lazy.compactMap({ self.areaPhase($0).runningMessage }).first {
            return .working(message)
        }
        let latest = CleanerArea.allCases.compactMap { areaPhase($0).finishedDate }.max()
        return .finished(latest ?? started)
    }

    public var checkupProgress: Double {
        let finished = CleanerArea.allCases.filter { areaPhase($0).isDone }.count
        return Double(finished) / Double(CleanerArea.allCases.count)
    }

    public func areaPhase(_ area: CleanerArea) -> Phase {
        switch area {
        case .cleanup: return junkPhase
        case .clutter: return filesPhase
        case .applications: return appsPhase.isRunning ? appsPhase : updates.phase
        case .protection: return pendingProtection && appsPhase.isRunning ? appsPhase : protection.phase
        case .performance: return performance.phase
        }
    }

    public var checkupInput: CheckupInput {
        var input = CheckupInput()
        input.junkBytes = junkTotalBytes
        input.junkSafeBytes = junkSafeBytes
        input.junkItems = JunkCategory.allCases.filter { $0 != .trash }.reduce(0) { $0 + items(in: $1).count }
        input.findings = protectionFindings.count
        input.likelyAdware = protectionFindings.filter { $0.level == .likelyAdware }.count
        input.tasks = performance.tasks.count
        input.updates = updates.available.count
        input.updateNames = updates.available.map(\.app.name)
        input.duplicateGroups = duplicates.count
        input.duplicateBytes = duplicates.reduce(0) { $0 + $1.reclaimableBytes }
        input.similarGroups = similar.count
        input.largeOldCount = largeOld.count
        input.largeOldBytes = largeOld.reduce(0) { $0 + $1.allocatedBytes }
        return input
    }

    public var checkupSummary: CheckupSummary {
        CheckupSummary.make(checkupInput)
    }

    /// Runs protection on the loaded apps; loads the apps first when they are stale.
    public func scanProtection(force: Bool = false) {
        if !force && isFresh(.apps) {
            protection.scan(apps: apps)
        } else {
            pendingProtection = true
            loadApps(force: true)
        }
    }

    /// Checks the loaded apps for updates; loads the apps first when they are stale.
    public func checkUpdates(force: Bool = false) {
        if !force && isFresh(.apps) {
            updates.check(apps: apps, online: settings.checkUpdatesOnline)
        } else {
            pendingUpdates = true
            pendingUpdatesForce = force
            loadApps(force: true)
        }
    }

    public func refreshPerformance() {
        performance.refresh(trashBytes: bytes(in: .trash), hasFullDiskAccess: hasFullDiskAccess)
    }

    public var protectionFindings: [ProtectionFinding] {
        protection.findings.filter { !settings.ignoredFindingIDs.contains($0.id) }
    }

    public func ignoreFinding(_ id: String) {
        updateSettings { settings in
            if !settings.ignoredFindingIDs.contains(id) {
                settings.ignoredFindingIDs.append(id)
            }
        }
    }

    public func unignoreFinding(_ id: String) {
        updateSettings { $0.ignoredFindingIDs.removeAll { $0 == id } }
    }

    public func groupSelection(_ group: JunkGroup) -> GroupSelection {
        group.selection(selected: settings.selectedCategories, nonEmpty: nonEmptyCategories)
    }

    /// Ticks or unticks every category of the group.
    public func setGroup(_ group: JunkGroup, selected: Bool) {
        updateSettings { settings in
            if selected {
                settings.selectedCategories.formUnion(group.categories)
            } else {
                settings.selectedCategories.subtract(group.categories)
            }
        }
    }

    public var nonEmptyCategories: Set<JunkCategory> {
        Set(JunkCategory.allCases.filter { !items(in: $0).isEmpty })
    }

    /// Every junk category except the Trash.
    public var junkTotalBytes: Int64 {
        JunkCategory.allCases.filter { $0 != .trash }.reduce(0) { $0 + bytes(in: $1) }
    }

    public var junkSafeBytes: Int64 {
        junkReviewItems.reduce(0) { $0 + $1.allocatedBytes }
    }

    public func scanDisk(_ target: DiskTarget) {
        diskTarget = target
        scanSpace(root: target.scanRoot(home: home))
    }

    // MARK: - Scan plumbing

    private var duplicateRootURLs: [URL] {
        if settings.duplicateRoots.isEmpty {
            return ["Downloads", "Documents", "Desktop"].map { home.appendingPathComponent($0, isDirectory: true) }
        }
        return settings.duplicateRoots.map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    private func makeEngine() -> DeletionEngine {
        DeletionEngine(policy: policy, trasher: trasher, running: running, log: log)
    }

    private func isFresh(_ kind: Kind) -> Bool {
        guard let finished = lastFinished[kind] else { return false }
        return Date().timeIntervalSince(finished) < Self.freshSeconds
    }

    /// Starts a new scan of `kind`, cancelling the previous one. Returns the token that guards its results.
    private func begin(_ kind: Kind, _ message: String) -> UUID {
        tasks[kind]?.cancel()
        let token = UUID()
        tokens[kind] = token
        setPhase(kind, .working(message))
        return token
    }

    private func isCurrent(_ kind: Kind, _ token: UUID) -> Bool {
        tokens[kind] == token
    }

    /// Marks the scan as done. False when a newer scan (or `cancel()`) took over.
    private func finish(_ kind: Kind, _ token: UUID) -> Bool {
        guard isCurrent(kind, token) else { return false }
        tokens[kind] = nil
        tasks[kind] = nil
        let now = Date()
        lastFinished[kind] = now
        setPhase(kind, .finished(now))
        return true
    }

    private func setPhase(_ kind: Kind, _ phase: Phase) {
        switch kind {
        case .junk: junkPhase = phase
        case .files: filesPhase = phase
        case .apps: appsPhase = phase
        case .space: spacePhase = phase
        }
    }

    /// Progress from a detached scan. Ignored once that scan is no longer current.
    nonisolated private func post(_ kind: Kind, _ token: UUID, _ message: String) {
        Task { @MainActor [weak self] in
            guard let self, self.isCurrent(kind, token) else { return }
            self.setPhase(kind, .working(message))
        }
    }

    private func applyJunk(_ result: JunkScanResult, token: UUID) {
        guard isCurrent(.junk, token) else { return }
        junk = result.items
        unreadableCategories = result.unreadable
        _ = finish(.junk, token)
    }

    private func applyFiles(large: [CleanableItem], duplicates groups: [DuplicateGroup],
                            similar similarGroups: [SimilarGroup], token: UUID) {
        guard isCurrent(.files, token) else { return }
        largeOld = large
        duplicates = groups
        similar = similarGroups
        selectedFileIDs = []
        _ = finish(.files, token)
    }

    private func applyApps(_ installed: [InstalledApp], orphans found: [CleanableItem], token: UUID) {
        guard isCurrent(.apps, token) else { return }
        apps = installed
        orphans = found
        if pendingProtection {
            pendingProtection = false
            protection.scan(apps: installed)
        }
        if pendingUpdates {
            pendingUpdates = false
            updates.check(apps: installed, online: settings.checkUpdatesOnline, force: pendingUpdatesForce)
            pendingUpdatesForce = false
        }
        _ = finish(.apps, token)
    }

    private func applySpace(_ node: SpaceNode, token: UUID) {
        guard isCurrent(.space, token) else { return }
        space = node
        _ = finish(.space, token)
    }

    private func failSpace(token: UUID) {
        guard isCurrent(.space, token) else { return }
        lastError = "Could not count the folder. Check that Ultra Mac can read it."
        _ = finish(.space, token)
    }

    // MARK: - After a removal

    private func applyRemoval(_ removed: [CleanableItem], removedIDs: Set<UUID>) {
        junk = junk.mapValues { $0.filter { !removedIDs.contains($0.id) } }
        largeOld.removeAll { removedIDs.contains($0.id) }
        orphans.removeAll { removedIDs.contains($0.id) }

        let removedBundles = Set(removed.compactMap { item -> String? in
            if case .appBundle(let bundleID) = item.source { return bundleID }
            return nil
        })
        apps.removeAll { removedBundles.contains($0.bundleID) }

        duplicates = duplicates.compactMap { group in
            let kept = group.items.filter { !removedIDs.contains($0.id) }
            guard kept.count >= 2 else { return nil }
            var updated = group
            updated.items = Self.recounted(kept)
            updated.clonedItemIDs.subtract(removedIDs)
            updated.reclaimableBytes = min(group.reclaimableBytes, group.fileBytes * Int64(kept.count - 1))
            return updated
        }
        similar = similar.compactMap { group in
            let kept = group.items.filter { !removedIDs.contains($0.id) }
            guard kept.count >= 2 else { return nil }
            var updated = group
            updated.items = Self.recounted(kept)
            return updated
        }

        excludedItemIDs.subtract(removedIDs)
        let live = Set((largeOld + duplicates.flatMap(\.items) + similar.flatMap(\.items)).map(\.id))
        selectedFileIDs.formIntersection(live)
    }

    /// Gives every remaining copy of a duplicate or similar group the new copy count, so the engine's last-copy guard stays right.
    private static func recounted(_ items: [CleanableItem]) -> [CleanableItem] {
        items.map { item in
            let source: CleanableSource
            switch item.source {
            case .duplicate(let groupID, _):
                source = .duplicate(groupID: groupID, copies: items.count)
            case .similarImage(let groupID, _):
                source = .similarImage(groupID: groupID, copies: items.count)
            default:
                return item
            }
            return CleanableItem(id: item.id, url: item.url, name: item.name, source: source, risk: item.risk,
                                 allocatedBytes: item.allocatedBytes, snapshot: item.snapshot,
                                 ownerBundleID: item.ownerBundleID, note: item.note, lastUsed: item.lastUsed)
        }
    }

    // MARK: - Persistence

    private static func loadSettings(_ defaults: UserDefaults) -> CleanerSettings {
        guard let data = defaults.data(forKey: CleanerSettings.key),
              let decoded = try? JSONDecoder().decode(CleanerSettings.self, from: data) else {
            return CleanerSettings()
        }
        return decoded
    }

    private static func loadReports(_ url: URL) -> [DeletionReport] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([DeletionReport].self, from: data)) ?? []
    }

    private func saveReports() {
        do {
            try FileManager.default.createDirectory(at: reportsURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(reports).write(to: reportsURL, options: .atomic)
        } catch {
            NSLog("Cleaner could not save its report history: %@", error.localizedDescription)
            lastError = "Could not save the report history."
        }
    }
}
