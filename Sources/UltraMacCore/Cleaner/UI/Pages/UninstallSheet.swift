import AppKit
import SwiftUI

/// Plan, tick, confirm, remove and undo for one app. Removal goes through `CleanerService.remove`
/// (the Trash, with Undo) after the same confirmation the Applications page uses.
struct UninstallSheet: View {
    let service: CleanerService
    let app: InstalledApp

    @Environment(\.dismiss) private var dismiss
    @State private var plan: UninstallPlan?
    @State private var ticked: Set<UUID> = []
    @State private var report: DeletionReport?
    @State private var removing = false
    @State private var appRemoved = false

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, PageMetrics.margin)
                .padding(.top, PageMetrics.margin)
                .padding(.bottom, Look.Space.large)
            if let report {
                CleanerReportBanner(report: report, onUndo: { undo(report) })
                    .padding(.horizontal, PageMetrics.margin)
                    .padding(.bottom, Look.Space.medium)
            }
            content
            Divider()
            footer
                .padding(.horizontal, PageMetrics.margin)
                .padding(.vertical, Look.Space.large)
        }
        .frame(minWidth: 620, idealWidth: 680, minHeight: 480, idealHeight: 560)
        .task(id: app.id) { await loadPlan() }
    }

    // MARK: - Layout

    private var header: some View {
        HStack(spacing: Look.Space.medium) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                .resizable()
                .frame(width: 56, height: 56)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Look.Space.tight) {
                Text(app.name)
                    .font(.title3.weight(.semibold))
                Text(app.bundleID)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    @ViewBuilder private var content: some View {
        if let plan {
            if let blocked = plan.blockedReason {
                InfoCallout(title: blocked, systemImage: "lock")
                    .padding(.horizontal, PageMetrics.margin)
                    .padding(.bottom, Look.Space.medium)
            }
            ScrollView {
                SectionCard(lazy: true) {
                    CardRows(plan.items, dividerInset: PageMetrics.dividerInset + 28) { item in
                        CleanerItemRow(
                            item: item,
                            isOn: tickBinding(item.id),
                            onQuickLook: { CleanerQuickLook.shared.show($0) },
                            onIgnore: { service.ignore($0) }
                        )
                    }
                }
                .padding(.horizontal, PageMetrics.margin)
                .padding(.bottom, Look.Space.large)
            }
            .frame(maxHeight: .infinity)
        } else {
            ProgressView("Looking at leftovers…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var footer: some View {
        let chosen = (plan?.items ?? []).filter { ticked.contains($0.id) }
        let bytes = chosen.reduce(Int64(0)) { $0 + $1.allocatedBytes }
        return HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(CleanerFormat.count(chosen.count, "item")) selected, \(CleanerFormat.bytes(bytes))")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Text("Items of an app that is open are skipped until it quits.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if appRemoved {
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Uninstall…") { uninstall(chosen) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(plan?.blockedReason != nil || chosen.isEmpty || removing)
            }
        }
        .controlSize(.large)
    }

    private func tickBinding(_ id: UUID) -> Binding<Bool> {
        Binding(
            get: { ticked.contains(id) },
            set: { on in
                if on {
                    ticked.insert(id)
                } else {
                    ticked.remove(id)
                }
            })
    }

    // MARK: - Plan and removal

    private func loadPlan() async {
        let result = await service.plan(for: app)
        guard !Task.isCancelled else { return }
        plan = result
        ticked = result.preselected
    }

    private func isBundle(_ item: CleanableItem) -> Bool {
        if case .appBundle = item.source { return true }
        return false
    }

    private func uninstall(_ chosen: [CleanableItem]) {
        let includesApp = chosen.contains(where: isBundle)
        let related = chosen.filter { !isBundle($0) }.count
        let title: String
        if includesApp, related > 0 {
            title = "Move \(app.name) and \(CleanerFormat.count(related, "related item")) to the Trash?"
        } else if includesApp {
            title = "Move \(app.name) to the Trash?"
        } else {
            title = "Move \(CleanerFormat.count(chosen.count, "item")) to the Trash?"
        }
        guard Confirm.destructive(
            title,
            "You can put them back from the report until you empty the Trash.",
            action: "Move to Trash"
        ) else { return }

        let bundleIDs = Set(chosen.filter(isBundle).map(\.id))
        Task {
            removing = true
            let result = await service.remove(chosen, mode: .trash, dryRun: false)
            removing = false
            report = result
            if result.removed.contains(where: { bundleIDs.contains($0.id) }) {
                appRemoved = true
            } else {
                await loadPlan()
            }
        }
    }

    private func undo(_ report: DeletionReport) {
        Task {
            await service.undo(report)
            self.report = nil
            appRemoved = false
            service.loadApps(force: true)
            await loadPlan()
        }
    }
}
