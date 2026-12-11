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
            .background {
                if !phase.isDone {
                    AreaBackdrop(tint: CleanerHeroKind.checkup.tint, isAnimated: phase.isRunning)
                }
            }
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

    /// Idle has its own Run button in the hero, so the toolbar only offers Run Again and Stop.
    @ToolbarContentBuilder
    private var toolbarItems: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            if phase.isRunning {
                Button { service.cancelCheckup() } label: {
                    Label("Stop", systemImage: "stop.circle")
                }
                .keyboardShortcut(".", modifiers: .command)
            } else if phase.isDone {
                Button { service.runCheckup() } label: {
                    Label("Run Again", systemImage: "arrow.clockwise")
                }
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
        VStack(spacing: Look.Space.large * 1.5) {
            HeroOrb(kind: .checkup, size: CleanerStyle.heroOrb)
            VStack(spacing: Look.Space.small) {
                Text("Check Your Mac")
                    .font(.largeTitle.weight(.bold))
                Text("One scan looks for junk, things worth a look, slowdowns, app updates and clutter. Nothing is removed until you review it.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Button("Run Checkup") { service.runCheckup() }
                .buttonStyle(.borderedProminent)
                .controlSize(.extraLarge)
                .keyboardShortcut("r")
            areaLabels
        }
        .frame(maxWidth: 560)
        .padding(Look.Space.large * 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var areaLabels: some View {
        HStack(spacing: Look.Space.large) {
            ForEach(CleanerArea.allCases) { area in
                Label {
                    Text(area.title)
                } icon: {
                    Image(systemName: area.symbol).foregroundStyle(area.tint)
                }
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .labelStyle(.titleAndIcon)
        .lineLimit(1)
    }

    // MARK: - Running

    private func runningView(_ message: String) -> some View {
        VStack(spacing: Look.Space.large * 1.5) {
            ZStack {
                ScanRing(progress: service.checkupProgress, tint: CleanerHeroKind.checkup.tint)
                    .frame(width: CleanerStyle.heroOrb + 28, height: CleanerStyle.heroOrb + 28)
                HeroOrb(kind: .checkup, size: CleanerStyle.heroOrb, isActive: true)
            }
            VStack(spacing: Look.Space.small) {
                Text("Checking Your Mac…")
                    .font(.title.weight(.bold))
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .multilineTextAlignment(.center)
            }
            VStack(alignment: .leading, spacing: Look.Space.small) {
                ForEach(CleanerArea.allCases) { area in
                    areaStatusRow(area)
                }
            }
            .frame(width: 280)
        }
        .frame(maxWidth: 560)
        .padding(Look.Space.large * 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func areaStatusRow(_ area: CleanerArea) -> some View {
        let state = service.areaPhase(area)
        return HStack(spacing: Look.Space.small) {
            Image(systemName: area.symbol)
                .foregroundStyle(area.tint)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(area.title)
                .font(.callout)
            Spacer(minLength: Look.Space.small)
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
            VStack(alignment: .leading, spacing: Look.Space.large * 1.5) {
                if !service.hasFullDiskAccess {
                    FullDiskAccessBanner(onOpen: openFullDiskAccess)
                }
                if let report = recentReport {
                    CleanerReportBanner(report: report, onUndo: { Task { await service.undo(report) } })
                }
                header
                resultsBody
            }
            .padding(Look.Space.large * 1.5)
            .frame(maxWidth: .infinity, alignment: .leading)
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
        HStack(alignment: .firstTextBaseline, spacing: Look.Space.large) {
            VStack(alignment: .leading, spacing: Look.Space.tight) {
                Text(service.checkupStopped ? "Checkup Stopped" : "Here’s What the Checkup Found")
                    .font(.title.weight(.bold))
            }
            Spacer(minLength: Look.Space.large)
            Button("Run Again") { service.runCheckup() }
                .buttonStyle(.bordered)
        }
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
            VStack(spacing: Look.Space.medium) {
                HeroOrb(kind: .checkup, size: 120)
                Text("Your Mac Looks Tidy")
                    .font(.title2.weight(.bold))
                Text("Nothing needs your attention right now.")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Look.Space.large)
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
