import AppKit
import SwiftUI

/// The "Optimise a Folder" section of the Optimiser page. Shows the sheet, and restores the last run's originals.
struct OptimiserBatchSection: View {
    let model: OptimiserBatchModel
    @State private var isPresented = false
    @State private var restoreNotice: String?

    var body: some View {
        Section("Optimise a Folder") {
            Text("Shrinks images, PDFs, videos and documents in a folder you choose. Nothing changes until you confirm.")
            Button(model.isBusy ? "Show Progress" : "Optimise a Folder…") { isPresented = true }
                .disabled(model.isRestoring)
                .sheet(isPresented: $isPresented) { OptimiserBatchSheet(model: model) }
            if model.isBusy {
                if let progress = model.progress {
                    ProgressView(model.activity, value: Double(progress.done), total: Double(max(1, progress.total)))
                } else {
                    ProgressView(model.activity)
                }
            } else if model.isRestoring {
                ProgressView("Restoring originals…")
            } else if model.lastManifest != nil {
                LabeledContent("Last run", value: OptimiserBatchFormat.bytes(model.lastRunSavings) + " saved")
                LabeledContent("Originals") {
                    Button("Restore Originals…", action: restore)
                }
                if let restoreNotice { Text(restoreNotice).foregroundStyle(.secondary) }
            }
        }
    }

    private func restore() {
        guard Confirm.destructive(
            "Restore the originals?", "Files changed since then are kept as they are.", action: "Restore"
        ) else { return }
        Task {
            let outcome = await model.restoreLastRun()
            restoreNotice = outcome.skipped.isEmpty
                ? "Restored \(outcome.restored.formatted()) files."
                : "Restored \(outcome.restored.formatted()) files. \(outcome.skipped.count.formatted()) kept as they are."
        }
    }
}

/// The sheet: choose a folder, pick what to optimise, estimate, then run.
struct OptimiserBatchSheet: View {
    @Bindable var model: OptimiserBatchModel
    @Environment(\.dismiss) private var dismiss
    @State private var askToRun = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Folder") {
                    HStack {
                        Text(folderPath).lineLimit(1).truncationMode(.middle)
                        Button("Choose…", action: chooseFolder).disabled(isBusy)
                    }
                }
            }
            Section("Types") {
                ForEach(FileCategory.allCases.filter { $0 != .other }) { category in
                    Toggle(category.title, isOn: categoryBinding(category))
                }
            }
            Section {
                Picker("Quality", selection: $model.options.quality) {
                    Text("Near Lossless").tag(Quality.nearLossless)
                    Text("Smaller").tag(Quality.smaller)
                }
                Toggle("Remove image metadata", isOn: $model.options.stripImageMetadata)
                Toggle("Allow format changes (WAV and AIFF to Apple Lossless)", isOn: $model.options.allowFormatChange)
                Toggle("Keep originals in a backup folder", isOn: backupBinding)
            } footer: {
                Text("Backups use as much space as the originals until you delete them.")
            }
            if let error = model.errorMessage {
                Section { Text(error).foregroundStyle(.red) }
            }
            if !model.results.isEmpty {
                summarySection
                resultsSection
            }
        }
        .formStyle(.grouped)
        .disabled(isBusy)
        .frame(minWidth: 600, idealWidth: 680, minHeight: 480, idealHeight: 580)
        .safeAreaInset(edge: .bottom) { bottomBar }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(isBusy ? "Hide" : "Done") { dismiss() }
            }
        }
        .alert("Optimise \(model.files.count.formatted()) files in \(folderName)?", isPresented: $askToRun) {
            Button("Optimise") { model.run() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Originals are kept in the backup folder.")
        }
        .onExitCommand {
            if isBusy { model.cancel() } else { dismiss() }
        }
    }

    // MARK: - Sections

    private var summarySection: some View {
        Section {
            HStack(alignment: .top) {
                figure(OptimiserBatchFormat.bytes(model.summary.bytesSaved), model.summary.estimated > 0 ? "Potential savings" : "Saved")
                figure(model.summary.changed.formatted(), "Changed")
                figure(model.summary.estimated.formatted(), "Estimated")
                figure(model.summary.skipped.formatted(), "Skipped")
                figure(model.summary.failed.formatted(), "Failed")
            }
        }
    }

    private var resultsSection: some View {
        let rows = model.results.sorted { $0.bytesSaved > $1.bytesSaved }
        return Section("Files") {
            Table(rows) {
                TableColumn("File") { row in
                    Text(row.relativePath).lineLimit(1).truncationMode(.middle)
                }
                TableColumn("Type") { row in Text(row.category.title) }
                TableColumn("Before") { row in Text(OptimiserBatchFormat.bytes(row.bytesBefore)).monospacedDigit() }
                TableColumn("After") { row in
                    Text(row.bytesAfter.map(OptimiserBatchFormat.bytes) ?? "–").monospacedDigit()
                }
                TableColumn("Saved") { row in
                    Text(row.bytesSaved > 0 ? OptimiserBatchFormat.bytes(row.bytesSaved) : "–").monospacedDigit()
                }
                TableColumn("Status") { row in Text(OptimiserBatchFormat.status(row.outcome)).lineLimit(1) }
            }
            .frame(minHeight: 200)
        }
    }

    private var bottomBar: some View {
        HStack {
            if isBusy {
                Text(model.activity)
                if let progress = model.progress, progress.total > 0 {
                    ProgressView(value: Double(progress.done), total: Double(progress.total))
                    Text("\(progress.done) of \(progress.total)").monospacedDigit()
                    Text(progress.currentPath.map { ($0 as NSString).lastPathComponent } ?? "")
                        .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                } else {
                    ProgressView().controlSize(.small)
                }
                Spacer()
                Button("Cancel", action: model.cancel).disabled(model.isCancelling)
            } else {
                Spacer()
                Button("Estimate", action: model.estimate)
                    .disabled(model.stage != .ready || model.files.isEmpty)
                Button("Optimise \(model.files.count.formatted()) Files…", action: startRun)
                    .disabled(model.stage != .ready || model.files.isEmpty)
            }
        }
        .padding()
        .background(.bar)
    }

    private func figure(_ value: String, _ caption: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title2).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(caption).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Actions and state

    private var isBusy: Bool {
        model.isBusy
    }

    private var folderPath: String {
        model.folder.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? "No folder chosen"
    }

    private var folderName: String {
        model.folder.map { ($0.path as NSString).lastPathComponent } ?? "this folder"
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = false
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.choose(url)
    }

    /// With backups, a plain confirmation. Without, the destructive one, because originals are not kept.
    private func startRun() {
        if model.options.backup == .backupFolder {
            askToRun = true
        } else if Confirm.destructive(
            "Optimise \(model.files.count.formatted()) files in \(folderName)?",
            "Originals are not kept. Files are replaced only when the result is smaller.",
            action: "Optimise"
        ) {
            model.run()
        }
    }

    private func categoryBinding(_ category: FileCategory) -> Binding<Bool> {
        Binding(
            get: { model.options.categories.contains(category) },
            set: { on in
                if on { model.options.categories.insert(category) } else { model.options.categories.remove(category) }
            }
        )
    }

    private var backupBinding: Binding<Bool> {
        Binding(
            get: { model.options.backup == .backupFolder },
            set: { on in model.options.backup = on ? .backupFolder : .none }
        )
    }
}

/// Text for the batch views. Kept apart so the sheet and the section read the same numbers.
enum OptimiserBatchFormat {
    static func bytes(_ value: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: value)
    }

    static func status(_ outcome: BatchOutcome) -> String {
        switch outcome {
        case .replaced: "Replaced"
        case .estimated: "Estimated"
        case .skipped(let reason): reason.message
        case .failed(let message): message
        }
    }
}
