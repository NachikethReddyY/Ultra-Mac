import SwiftUI

/// The Checkup page: one scan across five areas. Before the first run it explains
/// itself, while running it shows each area's progress, and afterwards it shows a card
/// for each area with findings. Nothing is removed here; removal goes through the review sheet.
struct CheckupView: View {
    let model: LauncherModel
    let service: CleanerService

    @State private var reviewingJunk = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var phase: CleanerService.Phase { service.checkupPhase }

    var body: some View {
        content
            .toolbar { toolbarItems }
            .navigationSubtitle(subtitle)
            .onChange(of: phase.isDone) { _, done in
                if done { announceFinished() }
            }
            .sheet(isPresented: $reviewingJunk) {
                CleanerReviewSheet(service: service, title: "Review Junk", items: service.junkReviewItems)
            }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .idle: idleView
        case .working(let message): runningView(message)
        case .finished: finishedView
        }
    }

    // MARK: - Toolbar and subtitle

    /// The page's one command is always in the same place: the toolbar's
    /// primary action. It runs the checkup, runs it again, or stops it.
    @ToolbarContentBuilder
    private var toolbarItems: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            if phase.isRunning {
                Button { service.cancelCheckup() } label: {
                    Label("Stop", systemImage: "stop.fill")
                }
                .help("Stop the checkup")
                .keyboardShortcut(".", modifiers: .command)
            } else {
                Button { service.runCheckup() } label: {
                    Label(phase.isDone ? "Run Again" : "Run Checkup", systemImage: "arrow.clockwise")
                }
                .help(phase.isDone ? "Check your Mac again" : "Check your Mac")
                .keyboardShortcut("r", modifiers: .command)
            }
        }
    }

    private var subtitle: String {
        switch phase {
        case .idle: ""
        case .working: "Scanning…"
        case .finished(let date):
            service.checkupStopped ? "Stopped · Updated \(CleanerFormat.date(date))" : "Updated \(CleanerFormat.date(date))"
        }
    }

    // MARK: - Never run

    private var idleView: some View {
        EmptyState(
            title: "Check Your Mac",
            message: "One scan looks for junk, things worth a look, slowdowns, app updates and clutter. Nothing is removed until you review it.",
            kind: .checkup
        ) {
            Button("Run Checkup") { service.runCheckup() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Running

    private func runningView(_ message: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PageMetrics.sectionSpacing) {
                AreaHeader(kind: .checkup, value: "Checking Your Mac…", caption: message, isScanning: true)
                VStack(alignment: .leading, spacing: PageMetrics.headerGap) {
                    if let progress = service.checkupProgress {
                        ProgressView(value: min(max(progress, 0), 1))
                    } else {
                        ProgressView().progressViewStyle(.linear)
                    }
                }
                .padding(.horizontal, Look.Space.tight)
                AreaSection(title: "Areas") {
                    CardRows(CleanerArea.allCases) { area in
                        areaStatusRow(area)
                    }
                }
            }
            .frame(maxWidth: Look.readableWidth, alignment: .leading)
            .padding(PageMetrics.margin)
            .frame(maxWidth: .infinity)
        }
    }

    private func areaStatusRow(_ area: CleanerArea) -> some View {
        let state = service.areaPhase(area)
        return CleanerRow(title: area.title) {
            HeroOrb(kind: CleanerHeroKind(area), size: Look.Icon.row)
        } trailing: {
            areaStatus(state)
                .frame(width: 20)
                .accessibilityLabel(statusLabel(state))
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func areaStatus(_ state: CleanerService.Phase) -> some View {
        if state.isRunning {
            ProgressView().controlSize(.small)
        } else if state.isDone {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
        } else {
            Image(systemName: "circle")
                .foregroundStyle(.tertiary)
        }
    }

    private func statusLabel(_ state: CleanerService.Phase) -> String {
        if state.isRunning { return "Running" }
        if state.isDone { return "Done" }
        return "Waiting"
    }

    // MARK: - Finished

    private var finishedView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PageMetrics.sectionSpacing) {
                if !service.hasFullDiskAccess {
                    FullDiskAccessBanner(onOpen: openFullDiskAccess)
                }
                if let report = recentReport {
                    CleanerReportBanner(report: report, onUndo: { Task { await service.undo(report) } })
                }
                header
                resultsBody
            }
            .frame(maxWidth: PageMetrics.readableWidth, alignment: .leading)
            .padding(PageMetrics.margin)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !service.junkReviewItems.isEmpty {
                SelectionBar(summary: "\(CleanerFormat.bytes(service.junkSafeBytes)) of safe junk ready to review") {
                    Button("Review Safe Junk…") { reviewingJunk = true }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    /// The newest removal or dry run, shown only while it is recent.
    private var recentReport: DeletionReport? {
        guard let report = service.reports.first,
              Date().timeIntervalSince(report.date) < 600,
              !report.dryRun, !report.removed.isEmpty else { return nil }
        return report
    }

    private var header: some View {
        let count = service.checkupSummary.withFindings.count
        return AreaHeader(
            kind: .checkup,
            value: service.checkupStopped ? "Checkup Stopped" : (count == 0 ? "All Clear" : "\(count) \(count == 1 ? "Area Needs" : "Areas Need") a Look"),
            caption: subtitle,
            isScanning: false
        )
    }

    @ViewBuilder
    private var resultsBody: some View {
        let summary = service.checkupSummary
        // Areas that never ran look clean in the summary, so a stopped checkup says so instead.
        if service.checkupStopped {
            Label("Stopped before every area finished. These results are partial; Run Again checks everything.",
                  systemImage: "stop.circle")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        if !summary.withFindings.isEmpty {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: Look.Space.large)],
                      spacing: Look.Space.large) {
                ForEach(Array(summary.withFindings.enumerated()), id: \.element.id) { index, result in
                    AreaCard(result: result,
                             isScanning: service.areaPhase(result.area).isRunning,
                             index: index) {
                        model.sidebarSelection = .cleaner(result.area.page)
                    }
                }
            }
        } else if !service.checkupStopped {
            EmptyState(title: "Your Mac Looks Tidy", message: "Nothing needs your attention right now.",
                       systemImage: "checkmark.circle", tint: Look.Status.ready)
        }
        if !service.checkupStopped, !summary.cleanAreas.isEmpty {
            Label("Nothing to do in \(Self.joined(summary.cleanAreas.map(\.title))).",
                  systemImage: "checkmark.circle")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    /// "A", "A and B", "A, B and C".
    private static func joined(_ names: [String]) -> String {
        guard let last = names.last else { return "" }
        let head = names.dropLast()
        return head.isEmpty ? last : head.joined(separator: ", ") + " and " + last
    }

    // MARK: - Actions

    private func openFullDiskAccess() {
        CleanerLinks.open(SettingsLinks.fullDiskAccess)
    }

    /// Tells VoiceOver how the checkup ended, one clause per area.
    private func announceFinished() {
        let clauses = service.checkupSummary.results.map { result in
            result.hasFindings
                ? "\(result.area.title): \(result.headline) \(result.unit)"
                : "\(result.area.title): nothing to do"
        }
        let lead = service.checkupStopped ? "Checkup stopped. " : "Checkup finished. "
        AccessibilityNotification.Announcement(lead + clauses.joined(separator: ". ") + ".")
            .post()
    }
}
