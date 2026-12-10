import Charts
import SwiftUI

/// The Optimiser page's sections: what it has saved, the folders it watches,
/// and the files it handled lately.
struct OptimiserSettingsView: View {
    let service: OptimiserService

    var body: some View {
        if service.settings.rules.isEmpty { welcome }
        if !service.settings.rules.isEmpty || !service.recent.isEmpty { savings }
        OptimiserRulesView(service: service)
        OptimiserBatchSection(model: service.batch)
        recent
    }

    private var welcome: some View {
        Section {
            Text("Ultra Mac shrinks images in folders you choose, as they arrive.")
            HStack {
                Button("Add Screenshots Folder", action: addScreenshotsFolder)
                    .help((ScreenshotSettings.saveFolder().path as NSString).abbreviatingWithTildeInPath)
                Button("Add Folder…") { OptimiserRulesView.addFolder(to: service) }
            }
        } footer: {
            Text("Watched folders replace originals with no copy kept. Optimise a Folder keeps a backup unless you turn it off.")
        }
    }

    private func addScreenshotsFolder() {
        service.settings.upsert(FolderRule(
            folderPath: ScreenshotSettings.saveFolder().path,
            automations: [Automation(name: "Optimise", steps: [.optimise(.nearLossless)])]
        ))
    }

    private var savings: some View {
        let stats = OptimiserStats.from(service.recent, now: Date(), calendar: .current)
        let summary = SavingsSummary.from(service.recent, now: Date(), calendar: .current)
        let skipped = service.skipCounts.filter { $0.value > 0 }.sorted {
            $0.value != $1.value ? $0.value > $1.value : $0.key.rawValue < $1.key.rawValue
        }
        return Section("Savings") {
            HStack(alignment: .top) {
                figure(Self.bytes(stats.bytesSaved), "Saved")
                figure(stats.filesOptimised.formatted(), "Files")
                figure(Self.percent(stats.averageReduction), "Average")
                figure(Self.bytes(stats.thisWeek), "This week", detail: Self.comparison(stats))
            }
            LabeledContent("Status", value: service.status)
            Toggle(isOn: Binding(get: { service.settings.isPaused }, set: { service.setPaused($0) })) {
                Text("Pause optimising")
                if let notice = service.notice { Text(notice) }
            }
            if summary.byDay.contains(where: { $0.bytesSaved > 0 }) {
                Chart(summary.byDay) { item in
                    BarMark(
                        x: .value("Day", item.day, unit: .day),
                        y: .value("Saved", item.bytesSaved)
                    )
                }
                .chartYAxis {
                    AxisMarks { value in
                        AxisGridLine()
                        AxisValueLabel { Text(Self.bytes(Int64(value.as(Double.self) ?? 0))) }
                    }
                }
                .frame(height: 140)
                .accessibilityLabel("Bytes saved on each of the last 14 days")
            }
            if !stats.byFolder.isEmpty {
                Text("By folder").font(.headline)
                ForEach(stats.byFolder) { folder in
                    LabeledContent {
                        Text(Self.bytes(folder.bytesSaved)).monospacedDigit()
                    } label: {
                        Text((folder.folder as NSString).lastPathComponent)
                        Text(folder.files == 1 ? "1 file" : "\(folder.files) files")
                    }
                    .help((folder.folder as NSString).abbreviatingWithTildeInPath)
                }
            }
            if let win = stats.biggestWin {
                LabeledContent("Biggest win") {
                    Text("\(win.fileName), \(Self.bytes(win.bytesBefore)) → \(Self.bytes(win.bytesAfter))")
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            if stats.timeSpent > 0 {
                LabeledContent("Time spent", value: Self.duration(stats.timeSpent))
            }
            if !skipped.isEmpty {
                DisclosureGroup("Left alone") {
                    ForEach(skipped, id: \.key) { reason, count in
                        LabeledContent(Self.sentence(reason.message), value: count.formatted())
                    }
                }
            }
        }
    }

    private func figure(_ value: String, _ caption: String, detail: String? = nil) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title2).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(caption).font(.caption).foregroundStyle(.secondary)
            if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private static func comparison(_ stats: OptimiserStats) -> String? {
        guard let change = stats.weekChange else { return nil }
        if change == 0 { return "Same as last week" }
        return "\(change > 0 ? "↑" : "↓") \(percent(abs(change))) on last week"
    }

    private static func duration(_ seconds: TimeInterval) -> String {
        if seconds < 1 { return "Less than a second" }
        return Duration.seconds(seconds.rounded())
            .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide, maximumUnitCount: 2))
    }

    private static func sentence(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }

    private var recent: some View {
        let records = service.recent.sorted { $0.date > $1.date }.prefix(20)
        return Section("Recent Files") {
            if records.isEmpty {
                Text("Optimised files appear here.").foregroundStyle(.secondary)
            } else {
                ForEach(Array(records)) { record in row(record) }
                LabeledContent("History") {
                    Button("Clear…", role: .destructive, action: clear)
                }
            }
        }
    }

    private func row(_ record: SavingsRecord) -> some View {
        let folder = (record.folderPath as NSString).lastPathComponent
        return LabeledContent {
            VStack(alignment: .trailing, spacing: 2) {
                Label(Self.title(record.outcome), systemImage: Self.symbol(record.outcome))
                Text("\(Self.bytes(record.bytesBefore)) → \(Self.bytes(record.bytesAfter))")
                    .font(.subheadline.monospacedDigit())
            }
        } label: {
            Text(record.fileName).lineLimit(1).truncationMode(.middle)
            Text(record.outcome == .failed && !record.detail.isEmpty ? record.detail : "\(record.automationName) · \(folder)")
        }
    }

    private func clear() {
        guard Confirm.destructive(
            "Clear the savings history?", "Only the list is cleared. Optimised files are not changed.", action: "Clear"
        ) else { return }
        service.clearHistory()
    }

    private static func title(_ outcome: Outcome) -> String {
        switch outcome {
        case .replaced: "Replaced"
        case .keptLarger: "Kept original"
        case .failed: "Failed"
        }
    }

    private static func symbol(_ outcome: Outcome) -> String {
        switch outcome {
        case .replaced: "checkmark.circle"
        case .keptLarger: "equal.circle"
        case .failed: "exclamationmark.triangle"
        }
    }

    private static func bytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: bytes)
    }

    private static func percent(_ fraction: Double) -> String {
        fraction.formatted(.percent.precision(.fractionLength(0)))
    }
}
