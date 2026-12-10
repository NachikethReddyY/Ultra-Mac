import AppKit
import SwiftUI

/// The Cleaner's module settings, placed inside the module's grouped Form.
struct CleanerSettingsSections: View {
    let service: CleanerService

    var body: some View {
        fullDiskAccess
        applications
        protection
        files
        ignored
        history
    }

    // MARK: - Applications

    private var applications: some View {
        Section {
            Toggle("Check for app updates online", isOn: updatesOnline)
        } header: {
            Text("Applications")
        } footer: {
            Text("Asks each app’s own update feed or the App Store, the same places the apps ask.")
        }
    }

    private var updatesOnline: Binding<Bool> {
        Binding(
            get: { service.settings.checkUpdatesOnline },
            set: { value in
                service.updateSettings { $0.checkUpdatesOnline = value }
                // Re-check with the new setting only when the page has already checked once.
                if service.updates.phase != .idle { service.checkUpdates() }
            })
    }

    // MARK: - Protection

    @ViewBuilder private var protection: some View {
        if !service.settings.ignoredFindingIDs.isEmpty {
            Section {
                ForEach(service.settings.ignoredFindingIDs, id: \.self) { id in
                    HStack {
                        Label(findingTitle(id), systemImage: "eye.slash")
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button("Restore") {
                            service.unignoreFinding(id)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Restore \(findingTitle(id))")
                    }
                }
            } header: {
                Text("Protection")
            } footer: {
                Text("Findings you hid stay hidden until you restore them.")
            }
        }
    }

    /// The finding's title while it is still listed; otherwise the id's part after its kind.
    private func findingTitle(_ id: String) -> String {
        if let finding = service.protection.findings.first(where: { $0.id == id }) {
            return finding.title
        }
        let detail = id.split(separator: ":", maxSplits: 1).last.map(String.init) ?? id
        return detail.hasPrefix("/") ? displayPath(detail) : detail
    }

    // MARK: - Full Disk Access

    private var fullDiskAccess: some View {
        Section {
            LabeledContent {
                HStack(spacing: Look.Space.medium) {
                    Label(service.hasFullDiskAccess ? "Granted" : "Not Granted",
                          systemImage: service.hasFullDiskAccess ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(service.hasFullDiskAccess ? Color.green : Color.orange)
                    Button("Open System Settings…") {
                        PermissionKind.fullDiskAccess.request()
                        service.refreshPermission()
                    }
                }
            } label: {
                Text("Status")
            }
        } header: {
            Text("Full Disk Access")
        } footer: {
            Text("Lets Cleaner see the Trash, Mail downloads and app containers.")
        }
    }

    // MARK: - Files

    private var files: some View {
        Section {
            LabeledContent("Large files from") {
                HStack(spacing: Look.Space.small) {
                    Text("\(service.settings.largeFileMinMB) MB").monospacedDigit()
                    Stepper("Large files from", value: setting(\.largeFileMinMB), in: 50...5000, step: 50)
                        .labelsHidden()
                }
            }
            LabeledContent("Old after") {
                HStack(spacing: Look.Space.small) {
                    Text("\(service.settings.oldFileDays) days").monospacedDigit()
                    Stepper("Old after", value: setting(\.oldFileDays), in: 30...1825, step: 30)
                        .labelsHidden()
                }
            }
            duplicateFolders
            Toggle("Find similar images", isOn: setting(\.findSimilarImages))
            Picker("App leftovers", selection: setting(\.matchTier)) {
                Text("Strict").tag(MatchTier.strict)
                Text("Also Match by Name").tag(MatchTier.enhanced)
            }
            .pickerStyle(.menu)
        } header: {
            Text("Files")
        } footer: {
            Text("Strict matches leftovers by bundle identifier only. Name matches are shown as Check First and are never selected.")
        }
    }

    @ViewBuilder private var duplicateFolders: some View {
        if service.settings.duplicateRoots.isEmpty {
            LabeledContent("Duplicate folders") {
                HStack(spacing: Look.Space.medium) {
                    Text("Downloads, Documents and Desktop").foregroundStyle(.secondary)
                    Button("Add Folder…", action: addDuplicateFolder)
                }
            }
        } else {
            LabeledContent("Duplicate folders") {
                Button("Add Folder…", action: addDuplicateFolder)
            }
            ForEach(service.settings.duplicateRoots, id: \.self) { path in
                HStack {
                    Label(displayPath(path), systemImage: "folder")
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Remove") {
                        service.updateSettings { $0.duplicateRoots.removeAll { $0 == path } }
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
    }

    private func addDuplicateFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Add"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let path = url.standardizedFileURL.path
        service.updateSettings { settings in
            if !settings.duplicateRoots.contains(path) {
                settings.duplicateRoots.append(path)
            }
        }
    }

    // MARK: - Ignored

    private var ignored: some View {
        Section {
            if service.settings.ignoredPaths.isEmpty {
                LabeledContent {
                    Button("Add…", action: addIgnoredPath)
                } label: {
                    Text("Nothing is ignored.")
                        .foregroundStyle(.secondary)
                }
            } else {
                ForEach(service.settings.ignoredPaths, id: \.self) { path in
                    HStack {
                        Label(displayPath(path), systemImage: "eye.slash")
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button("Remove") {
                            service.unignore(path)
                        }
                        .buttonStyle(.borderless)
                    }
                }
                Button("Add…", action: addIgnoredPath)
            }
        } header: {
            Text("Ignored")
        } footer: {
            Text("Cleaner never offers these paths, or anything inside them.")
        }
    }

    private func addIgnoredPath() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Ignore"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        service.ignore(url)
    }

    // MARK: - History

    private var history: some View {
        Section {
            if service.reports.isEmpty {
                LabeledContent {
                    Button("Show Log in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([OperationLog.defaultURL])
                    }
                } label: {
                    Text("No removals yet.")
                        .foregroundStyle(.secondary)
                }
            } else {
                ForEach(service.reports) { report in
                    HStack(alignment: .firstTextBaseline) {
                        Image(systemName: report.mode == .trash ? "trash" : "xmark.bin")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(headline(for: report))
                            Text(CleanerFormat.date(report.date))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if report.canUndo {
                            Button("Undo") {
                                Task { await service.undo(report) }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
                Button("Show Log in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([OperationLog.defaultURL])
                }
            }
        } header: {
            Text("History")
        } footer: {
            if let error = service.lastError {
                Text(error)
                    .foregroundStyle(Look.Status.error)
            } else {
                Text("Recent removals are listed here. The log keeps every operation.")
            }
        }
    }

    private func headline(for report: DeletionReport) -> String {
        let count = CleanerFormat.count(report.removed.count, "item")
        let size = CleanerFormat.bytes(report.bytesFreed)
        let verb = report.mode == .trash ? "Moved to the Trash" : "Removed permanently"
        return "\(verb): \(count), \(size)"
    }

    // MARK: - Helpers

    private func setting<Value>(_ keyPath: WritableKeyPath<CleanerSettings, Value>) -> Binding<Value> {
        Binding(
            get: { service.settings[keyPath: keyPath] },
            set: { value in service.updateSettings { $0[keyPath: keyPath] = value } })
    }

    private func displayPath(_ path: String) -> String {
        CleanerPath.display(URL(fileURLWithPath: path))
    }
}
