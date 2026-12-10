import AppKit
import SwiftUI

/// Clutter: duplicates, similar images, and large or old files. Nothing is selected for you.
struct ClutterView: View {
    let service: CleanerService

    @State private var query = ""
    @State private var sort: LargeSort = .size
    @State private var reviewing = false
    @State private var showDuplicates = true
    @State private var showSimilar = true
    @State private var showLarge = true

    private enum LargeSort: String, CaseIterable, Identifiable {
        case size, name, lastOpened

        var id: String { rawValue }

        var title: String {
            switch self {
            case .size: "Size"
            case .name: "Name"
            case .lastOpened: "Last Opened"
            }
        }
    }

    private var phase: CleanerService.Phase { service.filesPhase }
    private var needle: String { query.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        page
            .safeAreaInset(edge: .bottom, spacing: 0) { selectionBar }
            .searchable(text: $query, placement: .toolbar, prompt: "Search Files")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Picker("Sort By", selection: $sort) {
                            ForEach(LargeSort.allCases) { option in
                                Text(option.title).tag(option)
                            }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        Label("Sort By", systemImage: "arrow.up.arrow.down")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { service.scanFiles(force: true) } label: {
                        Label("Scan Again", systemImage: "arrow.clockwise")
                    }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(phase.isRunning)
                }
            }
            .navigationTitle(CleanerPage.clutter.title)
            .navigationSubtitle(subtitle)
            .task { if phase == .idle { service.scanFiles() } }
            .sheet(isPresented: $reviewing) {
                CleanerReviewSheet(service: service, title: "Review Files", items: service.selectedFileItems)
            }
    }

    // MARK: - Page

    @ViewBuilder private var page: some View {
        if phase.isRunning && !hasFiles {
            ScanningState(kind: .clutter, message: phase.runningMessage ?? "", progress: nil, onStop: service.cancel)
        } else {
            AreaPage(kind: .clutter) {
                AreaHeader(
                    kind: .clutter,
                    value: phase.isRunning ? "Scanning…" : CleanerFormat.bytes(reclaimableBytes),
                    caption: "\(CleanerFormat.count(service.duplicates.count, "set")) of duplicates · "
                        + CleanerFormat.count(service.largeOld.count, "large or old file"),
                    note: "Nothing is selected for you. The last copy of a file is never removed.",
                    isScanning: phase.isRunning
                ) {
                    if phase.isRunning {
                        ScanRing(progress: nil, tint: CleanerHeroKind.clutter.tint).frame(width: 44, height: 44)
                    }
                }
                .pageEntrance(0)
                if let report = recentReport {
                    CleanerReportBanner(report: report, onUndo: { Task { await service.undo(report) } })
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
        if !hasFiles {
            emptyState
        } else if duplicateGroups.isEmpty && similarGroups.isEmpty && largeOld.isEmpty {
            ContentUnavailableView.search(text: needle)
                .frame(minHeight: 240)
        } else {
            if !duplicateGroups.isEmpty {
                VStack(alignment: .leading, spacing: PageMetrics.headerGap) {
                    SectionHeader(
                        title: "Duplicates",
                        subtitle: "\(CleanerFormat.count(duplicateGroups.count, "set")) · "
                            + "\(CleanerFormat.bytes(duplicateGroups.reduce(0) { $0 + $1.reclaimableBytes })) can be freed",
                        systemImage: "doc.on.doc",
                        tint: CleanerHeroKind.clutter.tint,
                        isExpanded: $showDuplicates)
                    if showDuplicates {
                        SectionCard(lazy: true) {
                            CardRows(duplicateGroups, dividerInset: PageMetrics.rowInset) { group in
                                DisclosureGroup {
                                    CardRows(group.items.filter(matches), dividerInset: PageMetrics.dividerInset + 28) {
                                        row($0, detail: nil)
                                    }
                                } label: {
                                    setLabel(
                                        first: group.items.first?.url,
                                        title: group.items.first?.name ?? "Duplicate Files",
                                        detail: "\(CleanerFormat.count(group.items.count, "copy")) · "
                                            + "\(CleanerFormat.bytes(group.reclaimableBytes)) can be freed",
                                        note: group.clonedItemIDs.isEmpty
                                            ? nil : "Some copies share storage, so less space is freed.",
                                        selectAll: { service.selectAllButNewest(group) })
                                }
                                .disclosureGroupStyle(.card)
                            }
                        }
                    }
                }
                .pageEntrance(1)
            }
            if !similarGroups.isEmpty {
                VStack(alignment: .leading, spacing: PageMetrics.headerGap) {
                    SectionHeader(
                        title: "Similar Images",
                        subtitle: CleanerFormat.count(similarGroups.count, "set"),
                        systemImage: "photo.on.rectangle",
                        tint: CleanerHeroKind.clutter.tint,
                        isExpanded: $showSimilar)
                    if showSimilar {
                        SectionCard(lazy: true) {
                            CardRows(similarGroups, dividerInset: PageMetrics.rowInset) { group in
                                DisclosureGroup {
                                    CardRows(group.items.filter(matches), dividerInset: PageMetrics.dividerInset + 28) {
                                        row($0, detail: nil)
                                    }
                                } label: {
                                    setLabel(
                                        first: group.items.first?.url,
                                        title: group.items.first?.name ?? "Similar Images",
                                        detail: "\(CleanerFormat.count(group.items.count, "image")) look alike",
                                        note: nil,
                                        selectAll: { selectAllButNewest(group.items) })
                                }
                                .disclosureGroupStyle(.card)
                            }
                        }
                    }
                }
                .pageEntrance(2)
            }
            if !largeOld.isEmpty {
                VStack(alignment: .leading, spacing: PageMetrics.headerGap) {
                    SectionHeader(
                        title: "Large and Old Files",
                        subtitle: "\(CleanerFormat.count(largeOld.count, "file")) · \(CleanerFormat.bytes(bytes(largeOld)))",
                        systemImage: "externaldrive",
                        tint: CleanerHeroKind.clutter.tint,
                        isExpanded: $showLarge)
                    if showLarge {
                        SectionCard(lazy: true) {
                            CardRows(largeOld, dividerInset: PageMetrics.dividerInset + 28) {
                                row($0, detail: lastOpened($0))
                            }
                        }
                    }
                    SectionFooter("Nothing is selected for you. Tick files, then review them.")
                }
                .pageEntrance(3)
            }
        }
    }

    @ViewBuilder private var emptyState: some View {
        if phase == .idle {
            EmptyState(title: "Not Scanned Yet",
                       message: "Scan to find duplicates, similar images, and large or old files.",
                       systemImage: "magnifyingglass")
        } else {
            EmptyState(title: "No Clutter Found",
                       message: "Duplicates, similar images, and large or old files are not piling up.",
                       systemImage: "checkmark.circle", tint: .teal)
        }
    }

    private func row(_ item: CleanableItem, detail: String?) -> some View {
        CleanerItemRow(item: item, isOn: selectionBinding(item.id), detail: detail,
                       onQuickLook: { CleanerQuickLook.shared.show($0) }, onIgnore: { service.ignore($0) })
    }

    /// The icon, title and count of one duplicate or similar-image set, with
    /// "Select All but Newest", which never ticks the newest copy.
    private func setLabel(first: URL?, title: String, detail: String, note: String?,
                          selectAll: @escaping () -> Void) -> some View {
        HStack(alignment: .center, spacing: Look.Space.medium) {
            if let first {
                RowIcon(.file(first), size: 32)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let note {
                    Text(note)
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: Look.Space.medium)
            Button("Select All but Newest", action: selectAll)
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
    }

    private var selectionBar: some View {
        let items = service.selectedFileItems
        let summary = items.isEmpty ? "Nothing selected"
            : "\(CleanerFormat.count(items.count, "item")) selected, \(CleanerFormat.bytes(bytes(items)))"
        return SelectionBar(summary: summary) {
            Button("Review…") { reviewing = true }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(items.isEmpty)
        }
    }

    // MARK: - Filtering and sorting

    private var hasFiles: Bool {
        !service.duplicates.isEmpty || !service.similar.isEmpty || !service.largeOld.isEmpty
    }

    private var duplicateGroups: [DuplicateGroup] {
        service.duplicates.filter { $0.items.contains(where: matches) }
    }

    private var similarGroups: [SimilarGroup] {
        service.similar.filter { $0.items.contains(where: matches) }
    }

    private var largeOld: [CleanableItem] {
        let rows = service.largeOld.filter(matches)
        switch sort {
        case .size: return rows.sorted { $0.allocatedBytes > $1.allocatedBytes }
        case .name: return rows.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .lastOpened: // least recently opened first: the best candidates lead
            return rows.sorted { ($0.lastUsed ?? .distantPast) < ($1.lastUsed ?? .distantPast) }
        }
    }

    private func matches(_ item: CleanableItem) -> Bool {
        needle.isEmpty
            || item.name.localizedCaseInsensitiveContains(needle)
            || CleanerPath.display(item.url).localizedCaseInsensitiveContains(needle)
    }

    private var reclaimableBytes: Int64 {
        service.duplicates.reduce(0) { $0 + $1.reclaimableBytes } + bytes(service.largeOld)
    }

    private func bytes(_ items: [CleanableItem]) -> Int64 {
        items.reduce(0) { $0 + $1.allocatedBytes }
    }

    private func lastOpened(_ item: CleanableItem) -> String {
        guard let date = item.lastUsed else { return "Last opened date unknown" }
        return "Last opened \(CleanerFormat.date(date))"
    }

    // MARK: - Selection and state

    private var recentReport: DeletionReport? {
        service.reports.first.flatMap {
            Date().timeIntervalSince($0.date) < 600 && !$0.dryRun && !$0.removed.isEmpty ? $0 : nil
        }
    }

    private var subtitle: String {
        if phase.isRunning { return "Scanning…" }
        return phase.finishedDate.map { "Updated \(CleanerFormat.date($0))" } ?? "Not scanned yet"
    }

    private func selectionBinding(_ id: UUID) -> Binding<Bool> {
        Binding(
            get: { service.selectedFileIDs.contains(id) },
            set: { on in
                if on { service.selectedFileIDs.insert(id) } else { service.selectedFileIDs.remove(id) }
            })
    }

    /// Same rule as `CleanerService.selectAllButNewest`, for similar-image sets.
    private func selectAllButNewest(_ items: [CleanableItem]) {
        let newest = items.max { $0.snapshot.modified < $1.snapshot.modified }
        service.selectedFileIDs.formUnion(items.filter { $0.id != newest?.id }.map(\.id))
    }
}
