import AppKit
import SwiftUI

/// Protection: read-only findings for login programs, browser extensions, apps and proxies.
/// The page says plainly that it is a read-only look, not a scanner. The only changes are a Trash move of a user
/// login agent (after review), an uninstall (its own sheet) and ignoring a finding.
struct ProtectionView: View {
    let model: LauncherModel
    let service: CleanerService

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var review: ReviewRequest?
    @State private var uninstalling: InstalledApp?
    @State private var notice: String?

    private struct ReviewRequest: Identifiable {
        let id = UUID()
        let title: String
        let items: [CleanableItem]
    }

    private var findings: [ProtectionFinding] { service.protectionFindings }
    private var scanning: Bool { service.protection.phase.isRunning }

    var body: some View {
        page
        .navigationTitle(CleanerPage.protection.title)
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { service.scanProtection(force: true) } label: {
                    Label("Scan Again", systemImage: "arrow.clockwise")
                }
                .keyboardShortcut("r")
                .disabled(scanning)
            }
        }
        .task { if service.protection.phase == .idle { service.scanProtection() } }
        .sheet(item: $review) { request in
            CleanerReviewSheet(service: service, title: request.title, items: request.items)
        }
        .sheet(item: $uninstalling) { app in
            UninstallSheet(service: service, app: app)
        }
    }

    // MARK: - Header

    private var headerValue: String {
        if scanning { return "Scanning…" }
        if !findings.isEmpty { return "\(findings.count)" }
        return service.protection.phase.isDone ? "All Clear" : "Not Checked"
    }

    private var headerCaption: String {
        if scanning { return service.protection.phase.runningMessage ?? "" }
        if !findings.isEmpty { return findings.count == 1 ? "item worth a look" : "items worth a look" }
        return service.protection.phase.isDone ? "Nothing worth a look was found" : "Run a check to look at your Mac"
    }

    private var headerNote: String {
        let status: String
        if let xprotect = service.protection.xprotect {
            let updated = xprotect.updated.map { ", updated \(CleanerFormat.date($0))" } ?? ""
            status = "active, version \(xprotect.version)\(updated)"
        } else {
            status = "not found"
        }
        return "Ultra Mac looks for signs of adware in login programs, browser extensions and apps. "
            + "It is not an antivirus. Apple’s XProtect is \(status)."
    }

    private var subtitle: String {
        if scanning { return "Scanning…" }
        guard let date = service.protection.phase.finishedDate else { return "Not checked yet" }
        return "Updated \(CleanerFormat.date(date))"
    }

    // MARK: - Body

    @ViewBuilder private var page: some View {
        if scanning && service.protection.findings.isEmpty {
            ScanningState(kind: .protection, message: service.protection.phase.runningMessage ?? "",
                          progress: nil, onStop: { service.protection.cancel() })
        } else {
            AreaPage(kind: .protection) {
                AreaHeader(kind: .protection, value: headerValue, caption: headerCaption, note: headerNote,
                           isScanning: scanning)
                    .pageEntrance(0)
                if let notice {
                    InfoCallout(title: notice, systemImage: "exclamationmark.circle", tint: .orange)
                }
                if findings.isEmpty {
                    EmptyState(title: "Nothing Worth a Look",
                               message: "Login programs, browser extensions and apps look as expected.",
                               systemImage: "checkmark.shield", tint: CleanerHeroKind.protection.tint)
                } else {
                    ForEach(Array(kindsWithFindings.enumerated()), id: \.element) { index, kind in
                        section(kind).pageEntrance(index + 1)
                    }
                }
            }
        }
    }

    private var kindsWithFindings: [FindingKind] {
        FindingKind.allCases.filter { kind in findings.contains { $0.kind == kind } }
    }

    private func section(_ kind: FindingKind) -> some View {
        let rows = findings.filter { $0.kind == kind }
        return VStack(alignment: .leading, spacing: PageMetrics.headerGap) {
            SectionHeader(title: kind.title, subtitle: CleanerFormat.count(rows.count, "item"),
                          systemImage: kind.symbol, tint: CleanerHeroKind.protection.tint)
            SectionCard {
                CardRows(rows, dividerInset: PageMetrics.rowInset + 36 + Look.Space.medium) { finding in
                    row(finding)
                }
            }
            footer(for: kind)
        }
    }

    @ViewBuilder private func footer(for kind: FindingKind) -> some View {
        switch kind {
        case .loginProgram:
            SectionFooter("Removing a login program takes effect after you log out.")
        case .browserExtension:
            SectionFooter("Remove extensions from the browser’s Extensions page.")
        case .app:
            SectionFooter("Apps from the App Store and Apple are not checked.")
        case .browserPolicy:
            EmptyView()
        case .networkProxy:
            SectionFooter {
                HStack {
                    Text("Change this in Network settings.")
                    Button("Open Network Settings") { CleanerLinks.open(SettingsLinks.network) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
        }
    }

    // MARK: - Rows

    private func row(_ finding: ProtectionFinding) -> some View {
        let tint: Color = finding.level == .likelyAdware ? .red : .orange
        return HStack(alignment: .top, spacing: Look.Space.medium) {
            RowIcon(.symbol(finding.kind.symbol, tint), size: 36)
            VStack(alignment: .leading, spacing: Look.Space.tight) {
                HStack(spacing: Look.Space.small) {
                    Text(finding.title).font(.body.weight(.semibold)).lineLimit(1)
                    StatusChip(finding.level.title,
                               systemImage: finding.level == .likelyAdware ? "exclamationmark.triangle.fill" : "eye",
                               tint: tint)
                }
                Text(finding.subtitle)
                    .font(.subheadline).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(finding.reasons.enumerated()), id: \.offset) { _, reason in
                        Text("• " + reason).font(.callout)
                    }
                }
                .padding(.top, 2)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: Look.Space.medium)
            HStack(spacing: Look.Space.small) {
                if finding.revealURL != nil {
                    Button { reveal(finding) } label: { Label("Reveal", systemImage: "magnifyingglass") }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Reveal in Finder")
                }
                Menu {
                    commands(for: finding)
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
                .labelStyle(.iconOnly)
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("More actions for \(finding.title)")
            }
            .font(.title3)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, PageMetrics.rowInset)
        .padding(.vertical, Look.Space.medium)
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
        .contextMenu { commands(for: finding) }
    }

    @ViewBuilder private func commands(for finding: ProtectionFinding) -> some View {
        if finding.removableURL != nil {
            Button("Move to Trash…") { reviewRemoval(finding) }
        }
        if let bundleID = finding.appBundleID, let app = service.apps.first(where: { $0.bundleID == bundleID }) {
            Button("Uninstall…") { uninstalling = app }
        }
        if finding.kind == .loginProgram {
            Button("Open Login Items Settings") { CleanerLinks.open(SettingsLinks.loginItems) }
        }
        if finding.revealURL != nil {
            Button("Reveal in Finder") { reveal(finding) }
        }
        Button("Ignore") { service.ignoreFinding(finding.id) }
    }

    private func reveal(_ finding: ProtectionFinding) {
        guard let url = finding.revealURL else { return }
        CleanerLinks.reveal(url)
    }

    /// Builds the one-item review for a login agent. Nothing moves until the review sheet's Move to Trash.
    private func reviewRemoval(_ finding: ProtectionFinding) {
        guard let url = finding.removableURL else { return }
        Task {
            let item = await CleanableItem.make(url: url, source: .orphan, risk: .caution,
                                                sizer: DirectorySizer(),
                                                note: "Takes effect after you log out.")
            guard let item else {
                notice = "That login program can no longer be found."
                return
            }
            review = ReviewRequest(title: "Review Login Program", items: [item])
        }
    }
}
