import AppKit
import SwiftUI

/// The Applications page: available updates, leftovers of removed apps, then every app.
/// Updates are only reported. Apps update themselves, so the buttons open the App Store or
/// launch the app; nothing is downloaded or installed here. Removal opens `UninstallSheet`,
/// which asks before it moves anything to the Trash.
struct ApplicationsView: View {
    let service: CleanerService

    private enum Sort: String, CaseIterable, Identifiable {
        case name, size, lastOpened

        var id: String { rawValue }

        var title: String {
            switch self {
            case .name: "Name"
            case .size: "Size"
            case .lastOpened: "Last Opened"
            }
        }
    }

    /// An app with a newer version and where that version comes from.
    private struct UpdateOffer: Identifiable {
        let update: AppUpdate
        let version: String
        let source: UpdateSource
        var id: String { update.id }
    }

    private struct ReviewRequest: Identifiable {
        let id = UUID()
        let title: String
        let items: [CleanableItem]
    }

    @State private var query = ""
    @State private var sort: Sort = .name
    @State private var selectedAppID: String?
    @State private var uninstalling: InstalledApp?
    @State private var review: ReviewRequest?
    @State private var leftoversExpanded = false
    @State private var orphanTicks: Set<UUID> = []
    @FocusState private var listFocused: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        page
            .safeAreaInset(edge: .bottom, spacing: 0) { selectionBar }
            .searchable(text: $query, placement: .toolbar, prompt: "Search Apps")
            .toolbar { toolbarItems }
            .navigationSubtitle(subtitle)
            .task {
                if service.appsPhase == .idle { service.loadApps() }
                if service.updates.phase == .idle { service.checkUpdates() }
            }
            .sheet(item: $uninstalling) { app in
                UninstallSheet(service: service, app: app)
            }
            .sheet(item: $review) { request in
                CleanerReviewSheet(service: service, title: request.title, items: request.items)
            }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu {
                ForEach(Sort.allCases) { option in
                    Button {
                        sort = option
                    } label: {
                        if option == sort {
                            Label(option.title, systemImage: "checkmark")
                        } else {
                            Text(option.title)
                        }
                    }
                }
            } label: {
                Label("Sort By", systemImage: "arrow.up.arrow.down")
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Button {
                service.checkUpdates(force: true)
            } label: {
                Label("Check Again", systemImage: "arrow.clockwise")
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(isScanning)
        }
    }

    // MARK: - Header state

    /// The apps scan and the update check, whichever is running, else the latest finish.
    private var phase: CleanerService.Phase {
        if service.appsPhase.isRunning { return service.appsPhase }
        if service.updates.phase.isRunning { return service.updates.phase }
        let latest = [service.appsPhase.finishedDate, service.updates.phase.finishedDate].compactMap { $0 }.max()
        return latest.map { .finished($0) } ?? .idle
    }

    private var isScanning: Bool { phase.isRunning }

    private var subtitle: String {
        phase.runningMessage ?? phase.finishedDate.map { "Updated \(CleanerFormat.date($0))" } ?? ""
    }

    private var headline: String {
        let count = offers.count
        if count > 0 { return count == 1 ? "1 Update" : "\(count) Updates" }
        if service.updates.results.isEmpty { return isScanning ? "Checking…" : "Not Checked" }
        return unknownCount > 0 ? "No Updates Found" : "Up to Date"
    }

    private var caption: String {
        let total = service.apps.reduce(Int64(0)) { $0 + $1.bytes }
        return "\(CleanerFormat.count(service.apps.count, "app")) · \(CleanerFormat.bytes(total)) in total"
    }

    private var note: String? {
        if !service.settings.checkUpdatesOnline {
            return "Online update checks are off in Settings."
        }
        guard unknownCount > 0 else { return nil }
        return "\(CleanerFormat.count(unknownCount, "app")) could not be checked. Hover over an app’s status to see why."
    }

    private var unknownCount: Int {
        service.updates.results.values.filter { if case .unknown = $0.status { true } else { false } }.count
    }

    // MARK: - Content

    @ViewBuilder private var page: some View {
        if service.apps.isEmpty && isScanning {
            ScanningState(kind: .applications, message: phase.runningMessage ?? "Looking at installed apps…",
                          progress: nil, onStop: stop)
        } else if service.apps.isEmpty {
            EmptyState(title: "No Apps Found",
                       message: "Ultra Mac looks in /Applications and your Applications folder.",
                       kind: .applications)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            AreaPage(kind: .applications) {
                AreaHeader(kind: .applications, value: headline, caption: caption, note: note,
                           isScanning: isScanning) {
                    if isScanning {
                        ScanRing(progress: nil, tint: CleanerHeroKind.applications.tint).frame(width: 56, height: 56)
                    }
                }
                .pageEntrance(0)
                if !offers.isEmpty { updatesSection.pageEntrance(1) }
                if !service.orphans.isEmpty { leftoversSection.pageEntrance(2) }
                appsSection
            }
        }
    }

    private func stop() {
        service.cancel()
        service.updates.cancel()
    }

    private var updatesSection: some View {
        AreaSection(title: "Updates Available",
                    subtitle: CleanerFormat.count(offers.count, "update"),
                    systemImage: "arrow.down.circle",
                    tint: CleanerHeroKind.applications.tint,
                    footer: "Apps update themselves. Ultra Mac only tells you which have a newer version.") {
            CardRows(offers, dividerInset: PageMetrics.rowInset + 40 + Look.Space.medium) { offer in
                updateRow(offer)
            }
        }
    }

    private var offers: [UpdateOffer] {
        let ids = Set(service.apps.map(\.id))
        return service.updates.available.compactMap { update in
            guard ids.contains(update.app.id), matches(update.app),
                  case .available(let version, let source) = update.status else { return nil }
            return UpdateOffer(update: update, version: version, source: source)
        }
    }

    private func updateRow(_ offer: UpdateOffer) -> some View {
        let app = offer.update.app
        let button = offer.source.isAppStore ? "Update" : "Open App"
        let versions = offer.update.currentVersion == offer.version
            ? "\(offer.update.currentVersion) · a newer build is available"
            : "\(offer.update.currentVersion) → \(offer.version)"
        return CleanerRow(title: app.name, subtitle: versions, titleFont: .body.weight(.medium)) {
            RowIcon(.file(app.url), size: 40)
        } trailing: {
            HStack(spacing: Look.Space.medium) {
                StatusChip(offer.source.isAppStore ? "App Store" : "From the Developer")
                Button(button) { open(offer) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel("\(button) \(app.name)")
            }
        }
    }

    private var leftoversSection: some View {
        VStack(alignment: .leading, spacing: PageMetrics.headerGap) {
            SectionHeader(title: "Leftovers of Removed Apps",
                          subtitle: "\(CleanerFormat.count(service.orphans.count, "item")) · \(CleanerFormat.bytes(service.orphans.reduce(0) { $0 + $1.allocatedBytes }))",
                          systemImage: "shippingbox",
                          tint: CleanerHeroKind.applications.tint,
                          isExpanded: $leftoversExpanded) {
                Button("Review Leftovers…", action: reviewLeftovers)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(pickedOrphans.isEmpty)
            }
            if leftoversExpanded {
                SectionCard(lazy: true) {
                    CardRows(service.orphans, dividerInset: PageMetrics.dividerInset + 28) { item in
                        CleanerItemRow(
                            item: item,
                            isOn: orphanBinding(item.id),
                            onQuickLook: { CleanerQuickLook.shared.show($0) },
                            onIgnore: { service.ignore($0) }
                        )
                    }
                }
            }
        }
    }

    /// Leftovers the user ticked that are still in the inventory.
    private var pickedOrphans: [CleanableItem] {
        service.orphans.filter { orphanTicks.contains($0.id) }
    }

    private func orphanBinding(_ id: UUID) -> Binding<Bool> {
        Binding(
            get: { orphanTicks.contains(id) },
            set: { on in
                if on {
                    orphanTicks.insert(id)
                } else {
                    orphanTicks.remove(id)
                }
            })
    }

    private func reviewLeftovers() {
        let picked = pickedOrphans
        guard !picked.isEmpty else { return }
        review = ReviewRequest(title: "Leftovers of Removed Apps", items: picked)
    }

    private var appsSection: some View {
        VStack(alignment: .leading, spacing: PageMetrics.headerGap) {
            SectionHeader(title: "All Applications",
                          subtitle: CleanerFormat.count(visibleApps.count, "app"),
                          systemImage: "square.grid.2x2",
                          tint: CleanerHeroKind.applications.tint)
            SectionCard(lazy: true) {
                CardRows(visibleApps, dividerInset: PageMetrics.rowInset + 32 + Look.Space.medium) { app in
                    appRow(app)
                        .onTapGesture {
                            select(app.id)
                            listFocused = true
                        }
                        .contextMenu {
                            Button("Uninstall…") { uninstalling = app }
                                .disabled(!canUninstall(app))
                            Button("Reveal in Finder") { CleanerLinks.reveal(app.url) }
                            Button("Open") { launch(app) }
                        }
                }
            }
            .focusable()
            .focused($listFocused)
            .focusEffectDisabled()
            .onMoveCommand { direction in
                switch direction {
                case .up: moveSelection(-1)
                case .down: moveSelection(1)
                default: break
                }
            }
        }
    }

    private func appRow(_ app: InstalledApp) -> some View {
        CleanerRow(title: app.name,
                   subtitle: subtitle(for: app),
                   isSelected: selectedAppID == app.id,
                   isDimmed: app.isAppleApp) {
            RowIcon(.file(app.url), size: 32)
        } trailing: {
            HStack(spacing: Look.Space.large) {
                updateState(for: app)
                Text(CleanerFormat.bytes(app.bytes))
                    .font(.body)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 80, alignment: .trailing)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selectedAppID == app.id ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder private func updateState(for app: InstalledApp) -> some View {
        switch service.updates.results[app.id]?.status {
        case .available(let version, _)?:
            StatusChip("Update \(version)", tint: .accentColor)
        case .upToDate(_)?:
            Text("Up to Date")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        case .unknown(let reason)?:
            Text("Unknown")
                .font(.subheadline)
                .foregroundStyle(.tertiary)
                .help(reason)
        case nil:
            if service.updates.phase.isRunning {
                Text("Checking…")
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func subtitle(for app: InstalledApp) -> String {
        if app.isAppleApp { return "Part of macOS" }
        let opened = app.lastUsed.map { "Last opened \(CleanerFormat.date($0))" } ?? "Last opened unknown"
        return app.version.isEmpty ? opened : "\(app.version) · \(opened)"
    }

    private var visibleApps: [InstalledApp] {
        let matching = service.apps.filter(matches)
        switch sort {
        case .name:
            return matching.sorted(by: byName)
        case .size:
            return matching.sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : byName($0, $1) }
        case .lastOpened:
            return matching.sorted { ($0.lastUsed ?? .distantPast) > ($1.lastUsed ?? .distantPast) }
        }
    }

    private func matches(_ app: InstalledApp) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return needle.isEmpty || app.name.localizedCaseInsensitiveContains(needle)
            || app.bundleID.localizedCaseInsensitiveContains(needle)
    }

    private func byName(_ lhs: InstalledApp, _ rhs: InstalledApp) -> Bool {
        lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
    }

    // MARK: - Selection and actions

    private var selectedApp: InstalledApp? {
        service.apps.first { $0.id == selectedAppID }
    }

    private func select(_ id: String) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) { selectedAppID = id }
    }

    /// Up and down arrows move the selection through the visible apps; the first arrow press selects the first app.
    private func moveSelection(_ step: Int) {
        let apps = visibleApps
        guard !apps.isEmpty else { return }
        guard let current = apps.firstIndex(where: { $0.id == selectedAppID }) else {
            select(apps[0].id)
            return
        }
        select(apps[min(max(current + step, 0), apps.count - 1)].id)
    }

    @ViewBuilder private var selectionBar: some View {
        if let app = selectedApp {
            SelectionBar(summary: "\(app.name), \(CleanerFormat.bytes(app.bytes))") {
                Button("Open") { launch(app) }
                    .buttonStyle(.bordered)
                Button("Uninstall…") { uninstalling = app }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canUninstall(app))
            }
        }
    }

    /// Apple's apps and apps that cannot be deleted stay where they are.
    private func canUninstall(_ app: InstalledApp) -> Bool {
        !app.isAppleApp && app.isRemovable
    }

    private func open(_ offer: UpdateOffer) {
        switch offer.source {
        case .appStore(let trackID):
            guard let url = URL(string: "macappstore://apps.apple.com/app/id\(trackID)") else { return }
            CleanerLinks.open(url)
        case .developerFeed:
            launch(offer.update.app)
        }
    }

    private func launch(_ app: InstalledApp) {
        NSWorkspace.shared.openApplication(at: app.url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if let error {
                NSLog("Could not open %@: %@", app.name, error.localizedDescription)
            }
        }
    }
}

private extension UpdateSource {
    var isAppStore: Bool { if case .appStore = self { true } else { false } }
}
