import SwiftUI

/// Review before anything moves: every item with its size, a total, Dry Run and Move to Trash.
/// Junk items keep their ticks in the service; other items keep them here.
struct CleanerReviewSheet: View {
    let service: CleanerService
    let title: String
    let items: [CleanableItem]

    @Environment(\.dismiss) private var dismiss
    @State private var excluded: Set<UUID> = []
    @State private var dryRunReport: DeletionReport?
    @State private var working = false

    private struct ReviewGroup: Identifiable {
        let title: String
        let items: [CleanableItem]
        var id: String { title }
    }

    private var ticked: [CleanableItem] {
        items.filter { isTicked($0) }
    }

    private var tickedBytes: Int64 {
        ticked.reduce(0) { $0 + $1.allocatedBytes }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, PageMetrics.margin)
                .padding(.top, PageMetrics.margin)
                .padding(.bottom, Look.Space.large)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    ForEach(groups) { group in
                        AreaSection(
                            title: group.title,
                            subtitle: "\(CleanerFormat.count(group.items.count, "item")) · \(CleanerFormat.bytes(group.items.reduce(0) { $0 + $1.allocatedBytes }))",
                            lazy: true
                        ) {
                            CardRows(group.items, dividerInset: PageMetrics.dividerInset + 28) { item in
                                CleanerItemRow(
                                    item: item,
                                    isOn: binding(for: item),
                                    onQuickLook: { CleanerQuickLook.shared.show($0) },
                                    onIgnore: { service.ignore($0) }
                                )
                            }
                        }
                    }
                }
                .padding(.horizontal, PageMetrics.margin)
                .padding(.bottom, Look.Space.large)
            }
            if let dryRunReport {
                CleanerReportBanner(report: dryRunReport, onUndo: nil)
                    .padding(.horizontal, PageMetrics.margin)
                    .padding(.bottom, Look.Space.medium)
            }
            Divider()
            footer
                .padding(.horizontal, PageMetrics.margin)
                .padding(.vertical, Look.Space.large)
        }
        .frame(minWidth: 620, idealWidth: 680, minHeight: 520, idealHeight: 620)
    }

    private var header: some View {
        HStack(spacing: 14) {
            RowIcon(.symbol("trash", .accentColor), size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title3.weight(.semibold))
                Text("\(CleanerFormat.count(ticked.count, "item")) selected, \(CleanerFormat.bytes(tickedBytes))")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var footer: some View {
        HStack {
            Spacer()
            Button("Cancel") {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
            Button("Dry Run") {
                Task { await runDryRun() }
            }
            .disabled(ticked.isEmpty || working)
            Button("Move to Trash") {
                Task { await moveToTrash() }
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(ticked.isEmpty || working)
        }
        .controlSize(.large)
    }

    /// Groups in the order their first item appears.
    private var groups: [ReviewGroup] {
        var order: [String] = []
        var grouped: [String: [CleanableItem]] = [:]
        for item in items {
            let key = sectionTitle(for: item)
            if grouped[key] == nil { order.append(key) }
            grouped[key, default: []].append(item)
        }
        return order.map { ReviewGroup(title: $0, items: grouped[$0] ?? []) }
    }

    private func sectionTitle(for item: CleanableItem) -> String {
        switch item.source {
        case .junk(let category): category.title
        case .largeFile: "Large Files"
        case .oldFile: "Old Files"
        case .duplicate: "Duplicates"
        case .similarImage: "Similar Images"
        case .appBundle, .appLeftover: title
        case .orphan: "Leftovers of Removed Apps"
        }
    }

    private func isJunk(_ item: CleanableItem) -> Bool {
        if case .junk = item.source { return true }
        return false
    }

    private func isTicked(_ item: CleanableItem) -> Bool {
        if isJunk(item) {
            return !service.excludedItemIDs.contains(item.id)
        }
        return !excluded.contains(item.id)
    }

    private func binding(for item: CleanableItem) -> Binding<Bool> {
        let id = item.id
        if isJunk(item) {
            return Binding(
                get: { !service.excludedItemIDs.contains(id) },
                set: { on in
                    if on {
                        service.excludedItemIDs.remove(id)
                    } else {
                        service.excludedItemIDs.insert(id)
                    }
                })
        }
        return Binding(
            get: { !excluded.contains(id) },
            set: { on in
                if on {
                    excluded.remove(id)
                } else {
                    excluded.insert(id)
                }
            })
    }

    private func runDryRun() async {
        working = true
        dryRunReport = await service.remove(ticked, mode: .trash, dryRun: true)
        working = false
    }

    private func moveToTrash() async {
        working = true
        _ = await service.remove(ticked, mode: .trash, dryRun: false)
        working = false
        dismiss()
    }
}
