import AppKit
import SwiftUI

/// Cleanup: junk grouped by kind. Scanning only reads; removal goes through the review sheet.
struct CleanupView: View {
    let service: CleanerService

    @State private var query = ""
    @State private var reviewing = false

    private var phase: CleanerService.Phase { service.junkPhase }
    private var needle: String { query.trimmingCharacters(in: .whitespaces) }
    private var tint: Color { CleanerHeroKind.cleanup.tint }

    var body: some View {
        page
            .safeAreaInset(edge: .bottom, spacing: 0) { selectionBar }
            .searchable(text: $query, placement: .toolbar, prompt: "Search Junk")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { service.scanJunk(force: true) } label: {
                        Label("Scan Again", systemImage: "arrow.clockwise")
                    }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(phase.isRunning)
                }
            }
            .navigationTitle(CleanerPage.cleanup.title)
            .navigationSubtitle(subtitle)
            .task { if phase == .idle { service.scanJunk() } }
            .sheet(isPresented: $reviewing) {
                CleanerReviewSheet(service: service, title: "Review Junk", items: service.junkReviewItems)
            }
    }

    // MARK: - Page

    @ViewBuilder private var page: some View {
        if phase.isRunning && visibleGroups.isEmpty && trashItems.isEmpty {
            ScanningState(kind: .cleanup, message: phase.runningMessage ?? "", progress: nil,
                          onStop: service.cancel)
        } else {
            AreaPage(kind: .cleanup) {
                AreaHeader(
                    kind: .cleanup,
                    value: phase.isRunning ? "Scanning…" : CleanerFormat.bytes(service.junkTotalBytes),
                    caption: "of junk found · \(CleanerFormat.bytes(service.junkSafeBytes)) safe to remove",
                    note: "Nothing is removed until you review it.",
                    isScanning: phase.isRunning
                ) {
                    if phase.isRunning {
                        ScanRing(progress: nil, tint: tint).frame(width: 44, height: 44)
                    }
                }
                .pageEntrance(0)
                if let report = recentReport {
                    CleanerReportBanner(report: report, onUndo: { Task { await service.undo(report) } })
                }
                if !unreadable.isEmpty {
                    accessCallout
                }
                content
                if let error = service.lastError {
                    Text(error).font(.callout).foregroundStyle(Look.Status.error)
                }
            }
        }
    }

    // MARK: - Content

    @ViewBuilder private var content: some View {
        if visibleGroups.isEmpty && trashItems.isEmpty {
            emptyState
        } else {
            if !visibleGroups.isEmpty {
                junkSection
                    .pageEntrance(1)
            }
            if !trashItems.isEmpty {
                trashSection
                    .pageEntrance(2)
            }
        }
    }

    @ViewBuilder private var emptyState: some View {
        if phase == .idle {
            EmptyState(title: "Not Scanned Yet",
                       message: "Scan to see caches, logs and downloads that can go.",
                       systemImage: "magnifyingglass")
        } else if !needle.isEmpty {
            ContentUnavailableView.search(text: needle)
                .frame(minHeight: 240)
        } else {
            EmptyState(title: "No Junk Found",
                       message: "Caches, logs and downloads are already tidy.",
                       systemImage: "checkmark.circle", tint: .green)
        }
    }

    private var junkSection: some View {
        let visibleItems = visibleGroups.flatMap { visibleCategories(in: $0) }.flatMap { items(in: $0) }
        return AreaSection(
            title: "Junk",
            subtitle: "\(CleanerFormat.bytes(bytes(visibleItems))) in \(CleanerFormat.count(visibleGroups.count, "group"))",
            systemImage: CleanerPage.cleanup.symbol,
            tint: tint,
            footer: emptyFooter
        ) {
            CardRows(visibleGroups, dividerInset: 0) { group in
                groupDisclosure(group)
            }
        }
    }

    private var trashSection: some View {
        AreaSection(
            title: JunkGroup.trash.title,
            subtitle: CleanerFormat.bytes(bytes(service.trashItems)),
            systemImage: JunkGroup.trash.symbol,
            tint: .secondary,
            accessory: {
                Button("Empty Trash Items…", action: confirmEmptyTrash)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        ) {
            DisclosureGroup {
                CardRows(trashItems, dividerInset: PageMetrics.dividerInset) { item in
                    CleanerItemRow(item: item, isOn: nil, onQuickLook: { CleanerQuickLook.shared.show($0) })
                }
            } label: {
                Text("\(CleanerFormat.count(trashItems.count, "item")) in the Trash")
                    .font(.body)
            }
            .disclosureGroupStyle(.card)
        }
    }

    private var accessCallout: some View {
        InfoCallout(title: "Some places need Full Disk Access",
                    message: unreadable.map(\.title).joined(separator: ", "),
                    systemImage: "lock", tint: .orange) {
            Button("Allow…", action: openFullDiskAccess)
                .buttonStyle(.bordered)
        }
    }

    private func groupDisclosure(_ group: JunkGroup) -> some View {
        DisclosureGroup {
            CardRows(visibleCategories(in: group), dividerInset: PageMetrics.rowInset) { category in
                DisclosureGroup {
                    CardRows(items(in: category), dividerInset: PageMetrics.dividerInset + 28) { item in
                        CleanerItemRow(
                            item: item,
                            isOn: itemBinding(item.id),
                            onQuickLook: { CleanerQuickLook.shared.show($0) },
                            onIgnore: { service.ignore($0) })
                    }
                } label: {
                    categoryLabel(category)
                }
                .disclosureGroupStyle(.card)
            }
        } label: {
            groupLabel(group)
        }
        .disclosureGroupStyle(.card)
    }

    // MARK: - Rows

    private func groupLabel(_ group: JunkGroup) -> some View {
        HStack(spacing: Look.Space.medium) {
            TriStateCheckbox(state: service.groupSelection(group), label: "Select \(group.title)") { on in
                service.setGroup(group, selected: on)
            }
            .fixedSize()
            RowIcon(.symbol(group.symbol, tint))
            VStack(alignment: .leading, spacing: 2) {
                Text(group.title)
                    .font(.headline)
                Text(visibleCategories(in: group).map(\.title).joined(separator: ", "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: Look.Space.medium)
            if group.risk != .safe {
                StatusChip(group.risk.title)
            }
            Text(CleanerFormat.bytes(bytes(visibleCategories(in: group).flatMap { items(in: $0) })))
                .font(.body.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(minWidth: 72, alignment: .trailing)
        }
    }

    private func categoryLabel(_ category: JunkCategory) -> some View {
        HStack(alignment: .center, spacing: Look.Space.medium) {
            Toggle(category.title, isOn: categoryBinding(category))
                .toggleStyle(.checkbox)
                .labelsHidden()
            VStack(alignment: .leading, spacing: 2) {
                Text(category.title)
                    .font(.body)
                Text(category.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: Look.Space.medium)
            if category.risk != .safe {
                StatusChip(category.risk.title)
            }
            Text(CleanerFormat.bytes(bytes(items(in: category))))
                .font(.body)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(minWidth: 72, alignment: .trailing)
        }
    }

    // MARK: - Footer and selection

    private var unreadable: [JunkCategory] {
        JunkCategory.allCases.filter { service.unreadableCategories.contains($0) }
    }

    private var emptyCategories: [JunkCategory] {
        JunkCategory.allCases.filter {
            $0 != .trash && !service.unreadableCategories.contains($0) && service.items(in: $0).isEmpty
        }
    }

    private var emptyFooter: String? {
        guard phase.isDone, !emptyCategories.isEmpty else { return nil }
        return "Also checked and nothing found: \(emptyCategories.map(\.title).joined(separator: ", "))."
    }

    private var selectionBar: some View {
        let items = service.junkReviewItems
        let count = items.count
        let summary = count == 0 ? "Nothing selected"
            : "\(CleanerFormat.count(count, "item")) selected, \(CleanerFormat.bytes(bytes(items)))"
        return SelectionBar(summary: summary) {
            Button("Review…") { reviewing = true }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(count == 0)
        }
    }

    // MARK: - Filtering

    /// Groups with at least one non-empty, matching category. Trash is shown separately.
    private var visibleGroups: [JunkGroup] {
        JunkGroup.allCases.filter { $0 != .trash && !visibleCategories(in: $0).isEmpty }
    }

    private var trashItems: [CleanableItem] {
        items(in: .trash)
    }

    private func visibleCategories(in group: JunkGroup) -> [JunkCategory] {
        group.categories.filter { !items(in: $0).isEmpty }
    }

    /// Items of a category that match the search (all of them when the search is empty).
    private func items(in category: JunkCategory) -> [CleanableItem] {
        let all = service.items(in: category)
        guard !needle.isEmpty else { return all }
        return all.filter(matches)
    }

    private func matches(_ item: CleanableItem) -> Bool {
        item.name.localizedCaseInsensitiveContains(needle)
            || CleanerPath.display(item.url).localizedCaseInsensitiveContains(needle)
    }

    private func bytes(_ items: [CleanableItem]) -> Int64 {
        items.reduce(0) { $0 + $1.allocatedBytes }
    }

    // MARK: - Bindings, state and actions

    private func categoryBinding(_ category: JunkCategory) -> Binding<Bool> {
        Binding(
            get: { service.isCategorySelected(category) },
            set: { service.setCategory(category, selected: $0) })
    }

    private func itemBinding(_ id: UUID) -> Binding<Bool> {
        Binding(
            get: { !service.excludedItemIDs.contains(id) },
            set: { on in
                if on { service.excludedItemIDs.remove(id) } else { service.excludedItemIDs.insert(id) }
            })
    }

    private var recentReport: DeletionReport? {
        service.reports.first.flatMap {
            Date().timeIntervalSince($0.date) < 600 && !$0.dryRun && !$0.removed.isEmpty ? $0 : nil
        }
    }

    private var subtitle: String {
        if phase.isRunning { return "Scanning…" }
        return phase.finishedDate.map { "Updated \(CleanerFormat.date($0))" } ?? "Not scanned yet"
    }

    private func confirmEmptyTrash() {
        let items = service.trashItems
        let title = "Remove \(CleanerFormat.count(items.count, "item")) from the Trash permanently?"
        guard Confirm.destructive(title, "You can’t undo this.", action: "Remove") else { return }
        Task { await service.remove(items, mode: .permanent, dryRun: false) }
    }

    private func openFullDiskAccess() {
        PermissionKind.fullDiskAccess.request()
        service.refreshPermission()
    }
}
