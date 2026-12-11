import SwiftUI

/// The page for one installed feature: its switch, its settings, its keyboard
/// shortcuts, and removing it.
struct ModuleDetailView: View {
    let model: LauncherModel
    let moduleID: String

    var body: some View {
        if let row = model.row(moduleID) {
            let isOn = model.isEnabledBinding(for: row.id)
            Form {
                Section {
                    PaneHeader(
                        title: row.name,
                        summary: row.summary.isEmpty ? ModuleCatalog.entry(id: row.id)?.summary ?? "" : row.summary,
                        symbol: row.symbol,
                        tint: ModuleCatalog.tint(id: row.id),
                        status: isOn.wrappedValue ? .on : .off
                    ) {
                        Toggle(row.name, isOn: isOn)
                            .labelsHidden()
                            .toggleStyle(.switch)
                    }
                }
                if let settings = model.settingsView(for: row.id) {
                    settings
                }
                ShortcutsSection(model: model, row: row)
                RemoveFeatureSection(model: model, row: row)
            }
            .formStyle(.grouped)
            .navigationTitle(row.name)
        } else {
            ContentUnavailableView(
                "Not Installed",
                systemImage: "tray",
                description: Text("Install it from All Features.")
            )
        }
    }
}

/// One feature's actions, each with the shortcut that runs it from any app.
struct ShortcutsSection: View {
    let model: LauncherModel
    let row: HubModel.InstalledRow

    var body: some View {
        if !row.actions.isEmpty {
            Section {
                ForEach(row.actions) { action in
                    HStack(spacing: 8) {
                        Image(systemName: action.symbol)
                            .frame(width: 20)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(action.title)
                            if let hint = action.hint {
                                Text(hint).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 12)
                        ShortcutRecorderView(
                            combo: action.effectiveShortcut,
                            conflictOwner: action.conflictOwner,
                            hyper: model.hyperKey?.service.settings ?? HyperKeySettings()
                        ) { combo in
                            model.hub.setShortcut(moduleID: row.id, actionID: action.id, combo: combo)
                        }
                        Menu {
                            options(for: action)
                        } label: {
                            Label("More", systemImage: "ellipsis.circle")
                                .labelStyle(.iconOnly)
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("More")
                        .accessibilityLabel("Options for \(action.title)")
                    }
                    .contextMenu { options(for: action) }
                }
            } header: {
                Text("Keyboard Shortcuts")
            } footer: {
                Text("Shortcuts work in any app while \(row.name) is on.")
            }
        }
    }

    @ViewBuilder
    private func options(for action: HubModel.ActionRow) -> some View {
        Button("Run Now") { model.hub.run(actionID: action.id, in: row.id) }
            .disabled(!action.isRunnable)
        Divider()
        Button("Clear Shortcut") { model.hub.setShortcut(moduleID: row.id, actionID: action.id, combo: nil) }
            .disabled(action.effectiveShortcut == nil)
        Button("Restore Default Shortcut") { model.hub.resetShortcut(moduleID: row.id, actionID: action.id) }
    }
}

/// Takes a feature out of the app, keeping or erasing what it saved.
struct RemoveFeatureSection: View {
    let model: LauncherModel
    let row: HubModel.InstalledRow

    var body: some View {
        Section {
            LabeledContent {
                Button("Delete Data…", role: .destructive, action: deleteData)
                Button("Remove") {
                    model.hub.remove(id: row.id)
                    model.sidebarSelection = .features
                }
            } label: {
                Text("Remove Feature")
                Text("Remove keeps its settings. Delete Data also erases them.")
            }
        }
    }

    private func deleteData() {
        guard Confirm.destructive(
            "Delete the data for \(row.name)?",
            "This removes the feature and erases its settings and shortcuts. You can’t undo this.",
            action: "Delete Data"
        ) else { return }
        model.hub.deleteData(id: row.id)
        model.sidebarSelection = .features
    }
}
