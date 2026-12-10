import AppKit
import Charts
import SwiftUI

/// Performance: maintenance suggestions with real actions, live memory, the busiest processes
/// and startup items. Nothing is freed behind the user's back; quitting is a polite Quit, after a confirm.
struct PerformanceView: View {
    let model: LauncherModel
    let service: CleanerService

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var store: PerformanceStore { service.performance }

    var body: some View {
        Group {
            if store.memory == nil {
                VStack(spacing: Look.Space.large) {
                    HeroOrb(kind: .performance, size: CleanerStyle.heroOrb, isActive: true)
                    Text(store.phase.runningMessage ?? "Checking processes…")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    AreaPage(kind: .performance) {
                        AreaHeader(kind: .performance, value: headerValue, caption: headerCaption,
                                   isScanning: store.phase.isRunning)
                            .pageEntrance(0)
                        if !store.tasks.isEmpty { tasksSection(proxy).pageEntrance(1) }
                        memorySection.pageEntrance(2)
                        processesSection.id("processes").pageEntrance(3)
                        startupSection
                    }
                }
            }
        }
        .navigationTitle(CleanerPage.performance.title)
        .navigationSubtitle(store.phase.isRunning ? "Checking…" : "Updated \(CleanerFormat.date(store.phase.finishedDate))")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { service.refreshPerformance() } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .keyboardShortcut("r")
                .disabled(store.phase.isRunning)
            }
        }
        .task {
            if store.phase == .idle { service.refreshPerformance() }
            // The live table: CPU and memory every 3 seconds while this page is on screen.
            while !Task.isCancelled {
                await store.refreshProcesses()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    // MARK: - Header

    private var headerValue: String {
        let count = store.tasks.count
        if count == 0 { return store.memory == nil ? "Checking…" : "Running Well" }
        return count == 1 ? "1 Task" : "\(count) Tasks"
    }

    private var headerCaption: String {
        let pressure = Self.pressureWord(store.memory?.pressure ?? .unknown)
        let uptime = store.uptimeDays < 1 ? "up less than a day" : (Int(store.uptimeDays) == 1 ? "up 1 day" : "up \(Int(store.uptimeDays)) days")
        return "Memory pressure is \(pressure) · \(uptime)"
    }

    // MARK: - Tasks

    private func tasksSection(_ proxy: ScrollViewProxy) -> some View {
        AreaSection(title: "Tasks", systemImage: "checklist", tint: .orange) {
            CardRows(store.tasks, dividerInset: PageMetrics.rowInset + 32 + Look.Space.medium) { task in
                CleanerRow(title: task.title, subtitle: task.detail, titleFont: .body.weight(.medium),
                           subtitleLines: 2) {
                    RowIcon(.symbol(task.symbol, .orange), size: 32)
                } trailing: {
                    if let actionTitle = task.actionTitle {
                        Button(actionTitle) { perform(task.action, proxy: proxy) }
                            .buttonStyle(.bordered)
                    }
                }
            }
        }
    }

    private func perform(_ action: MaintenanceAction, proxy: ScrollViewProxy) {
        switch action {
        case .openURL(let url): CleanerLinks.open(url)
        case .openPage(let page): model.sidebarSelection = .cleaner(page)
        case .showProcesses:
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) { proxy.scrollTo("processes", anchor: .top) }
        case .info: break
        }
    }

    // MARK: - Memory

    private struct Segment: Identifiable {
        let id: String
        let bytes: UInt64
        let style: AnyShapeStyle
    }

    private func segments(_ memory: MemorySnapshot) -> [Segment] {
        let used = memory.appMemory + memory.wired + memory.compressed + memory.cachedFiles
        let free = memory.total > used ? memory.total - used : 0
        return [
            Segment(id: "App Memory", bytes: memory.appMemory, style: AnyShapeStyle(Color.blue)),
            Segment(id: "Wired", bytes: memory.wired, style: AnyShapeStyle(Color.orange)),
            Segment(id: "Compressed", bytes: memory.compressed, style: AnyShapeStyle(Color.purple)),
            Segment(id: "Cached Files", bytes: memory.cachedFiles, style: AnyShapeStyle(Color.gray)),
            Segment(id: "Free", bytes: free, style: AnyShapeStyle(.quaternary)),
        ]
    }

    @ViewBuilder private var memorySection: some View {
        if let memory = store.memory {
            let parts = segments(memory)
            AreaSection(title: "Memory", systemImage: "memorychip", tint: .orange,
                        footer: "macOS manages memory itself. Quitting apps you are not using is the only reliable way to give memory back.") {
                HStack(alignment: .center, spacing: 32) {
                    ZStack {
                        Chart(parts) { part in
                            SectorMark(angle: .value("Bytes", part.bytes), innerRadius: .ratio(0.62), angularInset: 1)
                                .foregroundStyle(part.style)
                        }
                        .chartLegend(.hidden)
                        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: memory)
                        VStack(spacing: 0) {
                            Text(Self.bytes(memory.used))
                                .font(.title2.weight(.bold)).fontDesign(.rounded).monospacedDigit()
                            Text("of \(Self.bytes(memory.total)) used")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 168, height: 168)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Memory")
                    .accessibilityValue("\(Self.bytes(memory.used)) of \(Self.bytes(memory.total)) used")
                    legend(parts)
                    Spacer(minLength: 0)
                }
                .padding(20)
                Divider()
                HStack(spacing: 0) {
                    metric(label: "Memory Pressure", value: Self.pressureWord(memory.pressure).capitalized,
                           color: Self.pressureColor(memory.pressure))
                    Divider().frame(height: 36)
                    metric(label: "Swap Used", value: Self.bytes(memory.swapUsed), color: .secondary)
                }
                .padding(.vertical, Look.Space.medium)
            }
        }
    }

    private func legend(_ parts: [Segment]) -> some View {
        let values: [String: UInt64] = Dictionary(uniqueKeysWithValues: parts.map { ($0.id, $0.bytes) })
        return Grid(alignment: .leading, horizontalSpacing: Look.Space.medium, verticalSpacing: Look.Space.medium) {
            ForEach(parts) { part in
                GridRow {
                    Circle().fill(part.style).frame(width: 10, height: 10).accessibilityHidden(true)
                    Text(part.id)
                    Text(Self.bytes(values[part.id] ?? 0))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .gridColumnAlignment(.trailing)
                }
            }
        }
        .font(.body)
    }

    private func metric(label: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(spacing: Look.Space.small) {
                Circle().fill(color).frame(width: 8, height: 8).accessibilityHidden(true)
                Text(value)
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, PageMetrics.rowInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Processes

    private var processesSection: some View {
        AreaSection(title: "Heavy Processes", subtitle: "Updated every 3 seconds", systemImage: "cpu", tint: .orange) {
            VStack(spacing: 0) {
                HStack(spacing: Look.Space.medium) {
                    Text("Process")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("CPU")
                        .frame(width: 64, alignment: .trailing)
                    Text("Memory")
                        .frame(width: 96, alignment: .trailing)
                    Color.clear.frame(width: 72, height: 1)
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, PageMetrics.rowInset)
                .padding(.vertical, Look.Space.small)
                Divider()
                CardRows(store.processes, dividerInset: PageMetrics.rowInset + 20 + Look.Space.medium) { process in
                    processRow(process)
                }
            }
        }
    }

    private func processRow(_ process: ProcessActivity) -> some View {
        HStack(spacing: Look.Space.medium) {
            HStack(spacing: Look.Space.medium) {
                processIcon(process)
                Text(process.name).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(String(format: "%.0f %%", process.cpuPercent))
                .monospacedDigit()
                .frame(width: 64, alignment: .trailing)
            Text(Self.bytes(process.memory))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 96, alignment: .trailing)
            Group {
                if process.isRegularApp, process.id != ProcessInfo.processInfo.processIdentifier {
                    Button("Quit…") { quit(process) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
            .frame(width: 72, alignment: .trailing)
        }
        .padding(.horizontal, PageMetrics.rowInset)
        .padding(.vertical, Look.Space.small)
        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
    }

    @ViewBuilder private func processIcon(_ process: ProcessActivity) -> some View {
        if process.isRegularApp, let icon = NSRunningApplication(processIdentifier: process.id)?.icon {
            Image(nsImage: icon).resizable().frame(width: 20, height: 20).accessibilityHidden(true)
        } else {
            Image(systemName: "gearshape").frame(width: 20).foregroundStyle(.secondary).accessibilityHidden(true)
        }
    }

    private func quit(_ process: ProcessActivity) {
        guard Confirm.destructive("Quit \(process.name)?", "The app can ask to save changes first.", action: "Quit") else {
            return
        }
        store.quit(pid: process.id)
    }

    // MARK: - Startup

    private var startupGroups: [(scope: StartupScope, items: [StartupItem])] {
        StartupScope.allCases.compactMap { scope in
            let items = store.startupItems.filter { $0.scope == scope }
            return items.isEmpty ? nil : (scope: scope, items: items)
        }
    }

    private var startupSection: some View {
        AreaSection(title: "Startup Items", systemImage: "power", tint: .orange, accessory: {
            Button("Open Login Items Settings") { CleanerLinks.open(SettingsLinks.loginItems) }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }) {
            if store.startupItems.isEmpty {
                Text("No startup items found.")
                    .foregroundStyle(.secondary)
                    .padding(PageMetrics.rowInset)
            }
            ForEach(Array(startupGroups.enumerated()), id: \.offset) { index, group in
                if index > 0 { Divider() }
                Text(group.scope.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, PageMetrics.rowInset)
                    .padding(.top, Look.Space.medium)
                    .padding(.bottom, Look.Space.tight)
                CardRows(group.items) { item in
                    startupRow(item)
                }
            }
        }
    }

    private func startupRow(_ item: StartupItem) -> some View {
        CleanerRow(title: item.label, subtitle: item.program ?? item.url.lastPathComponent) {
            RowIcon(.symbol("gearshape", .secondary))
        } trailing: {
            HStack(spacing: Look.Space.tight) {
                if item.isDisabled { StatusChip("Disabled") }
                if item.runsAtLoad { StatusChip("Opens at Login") }
                if item.keepsAlive { StatusChip("Keeps Running") }
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Formatting

    private static func bytes(_ value: UInt64) -> String {
        CleanerFormat.bytes(Int64(clamping: value))
    }

    private static func pressureWord(_ pressure: MemoryPressure) -> String {
        switch pressure {
        case .normal: "normal"
        case .warning: "high"
        case .critical: "critical"
        case .unknown: "unknown"
        }
    }

    private static func pressureColor(_ pressure: MemoryPressure) -> Color {
        switch pressure {
        case .normal: .green
        case .warning: .orange
        case .critical: .red
        case .unknown: .gray
        }
    }
}
