import AppKit
import QuickLookUI
import SwiftUI

/// Quick Look for one file in the system panel. SwiftUI has no Quick Look modifier on macOS.
@MainActor
final class CleanerQuickLook: NSObject, @preconcurrency QLPreviewPanelDataSource {
    static let shared = CleanerQuickLook()

    private var url: URL?

    func show(_ url: URL) {
        self.url = url
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        url == nil ? 0 : 1
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        url as NSURL?
    }
}

/// Byte and date text used by every Cleaner page.
enum CleanerFormat {
    static func bytes(_ value: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: value)
    }

    static func date(_ value: Date?) -> String {
        guard let value else { return "Never" }
        if abs(value.timeIntervalSinceNow) < 5 { return "just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        formatter.dateTimeStyle = .numeric
        return formatter.localizedString(for: value, relativeTo: Date())
    }

    static func count(_ value: Int, _ noun: String) -> String {
        value == 1 ? "1 \(noun)" : "\(value) \(noun)s"
    }
}

/// One cleanable item: optional checkbox, file icon, name, path, note, size and risk.
struct CleanerItemRow: View {
    let item: CleanableItem
    let isOn: Binding<Bool>?
    let detail: String?
    let onQuickLook: (URL) -> Void
    let onIgnore: ((URL) -> Void)?

    init(item: CleanableItem, isOn: Binding<Bool>?, detail: String? = nil,
         onQuickLook: @escaping (URL) -> Void, onIgnore: ((URL) -> Void)? = nil) {
        self.item = item
        self.isOn = isOn
        self.detail = detail
        self.onQuickLook = onQuickLook
        self.onIgnore = onIgnore
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    private var size: String { CleanerFormat.bytes(item.allocatedBytes) }

    private var note: String? {
        if let detail { return detail }
        return item.note.isEmpty ? nil : item.note
    }

    var body: some View {
        HStack(spacing: Look.Space.medium) {
            if let isOn {
                Toggle("", isOn: isOn)
                    .toggleStyle(.checkbox)
                    .labelsHidden()
            }
            RowIcon(.file(item.url))
            info
            Spacer(minLength: Look.Space.medium)
            if item.risk != .safe {
                StatusChip(item.risk.title)
            }
            Text(size)
                .font(.body)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(minWidth: 72, alignment: .trailing)
            moreMenu
        }
        .padding(.horizontal, PageMetrics.rowInset)
        .padding(.vertical, PageMetrics.rowVertical)
        .frame(maxWidth: .infinity, minHeight: PageMetrics.richRowHeight, alignment: .leading)
        .background { RowHighlight(isHovered: hovered) }
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
        .help(detail ?? "")
        .contextMenu { actions }
    }

    private var info: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.name)
                .font(.body)
                .lineLimit(1)
            Text(CleanerPath.display(item.url))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            if let note {
                Text(note)
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.name), \(size)")
    }

    private var moreMenu: some View {
        Menu {
            actions
        } label: {
            Image(systemName: "ellipsis.circle")
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More for \(item.name)")
    }

    @ViewBuilder private var actions: some View {
        Button("Reveal in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting([item.url])
        }
        Button("Quick Look") {
            onQuickLook(item.url)
        }
        if let onIgnore {
            Divider()
            Button("Ignore") {
                onIgnore(item.url)
            }
        }
    }
}

/// Idle, working (with Cancel) or finished.
struct CleanerPhaseView: View {
    let phase: CleanerService.Phase
    let onCancel: () -> Void

    var body: some View {
        switch phase {
        case .idle:
            EmptyView()
        case .working(let message):
            HStack(spacing: Look.Space.small) {
                ProgressView()
                    .controlSize(.small)
                Text(message)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: Look.Space.small)
                Button("Cancel", action: onCancel)
            }
        case .finished(let date):
            Text("Updated \(CleanerFormat.date(date))")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

/// The result of a removal or dry run, with what was left alone and Undo when it applies.
struct CleanerReportBanner: View {
    let report: DeletionReport
    let onUndo: (() -> Void)?

    var body: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Look.Space.small) {
                Label(headline, systemImage: report.dryRun ? "eye" : "trash")
                    .labelStyle(.titleAndIcon)
                    .font(.headline)
                if !report.skipped.isEmpty {
                    DisclosureGroup("\(CleanerFormat.count(report.skipped.count, "item")) left alone") {
                        VStack(alignment: .leading, spacing: Look.Space.small) {
                            ForEach(report.skipped) { skip in
                                Text(CleanerPath.display(URL(fileURLWithPath: skip.path)))
                                    .font(.subheadline)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text(skip.reason.message)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if let onUndo, report.canUndo {
                    HStack {
                        Spacer()
                        Button("Undo", action: onUndo)
                            .buttonStyle(.bordered)
                    }
                }
            }
            .padding(PageMetrics.rowInset)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var headline: String {
        let count = CleanerFormat.count(report.removed.count, "item")
        let size = CleanerFormat.bytes(report.bytesFreed)
        if report.dryRun {
            let verb = report.mode == .trash ? "would move to the Trash" : "would be removed permanently"
            return "Dry run: \(count) (\(size)) \(verb). Nothing changed."
        }
        if report.mode == .trash {
            return "Moved \(count) (\(size)) to the Trash."
        }
        return "Removed \(count) (\(size)) permanently."
    }
}

/// Explains what Full Disk Access adds and opens the settings pane.
struct FullDiskAccessBanner: View {
    let onOpen: () -> Void

    var body: some View {
        InfoCallout(title: "Allow Full Disk Access to see more",
                    message: "Adds the Trash, Mail downloads and app containers. Turn on Ultra Mac in Privacy & Security.",
                    systemImage: "lock.open.display", tint: .orange) {
            Button("Open Settings…", action: onOpen)
                .buttonStyle(.bordered)
        }
    }
}
