import AppKit
import SwiftUI

/// Disk Analyzer: where the space on a disk goes, as a sunburst or treemap, with a removal basket.
/// Nothing is removed here: "Review and Remove…" opens `CleanerReviewSheet`, which uses the DeletionEngine.
struct DiskAnalyzerView: View {
    let service: CleanerService

    private struct ReviewRequest: Identifiable {
        let id = UUID()
        let items: [CleanableItem]
    }

    /// Removability per node id, memoized per scan so hover redraws do not hit the disk again.
    @MainActor private final class RemovalMemo {
        var values: [String: Bool] = [:]
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @FocusState private var mapFocused: Bool

    @State private var mode: DiskMapCanvas.Mode = .sunburst
    /// Ids of the folders entered below the scan root, outermost first.
    @State private var path: [String] = []
    @State private var focusID: String?
    @State private var hoveredID: String?
    /// The removal basket by node id. Only nodes the policy allows ever enter it.
    @State private var basket: [String: SpaceNode] = [:]
    @State private var review: ReviewRequest?
    @State private var reviewBaseline: DeletionReport.ID?
    @State private var memo = RemovalMemo()

    private var home: URL { FileManager.default.homeDirectoryForCurrentUser }

    var body: some View {
        Group {
            if let root = service.space {
                page(root)
            } else if service.spacePhase.isRunning {
                ScanningState(kind: .disk, message: service.spacePhase.runningMessage ?? "Counting…",
                              progress: nil, onStop: { service.cancel() })
            } else {
                intro
            }
        }
        .navigationTitle(CleanerPage.diskAnalyzer.title)
        .navigationSubtitle(service.spacePhase.finishedDate.map { "Updated \(CleanerFormat.date($0))" }
                            ?? service.spacePhase.runningMessage ?? "")
        .toolbar { diskToolbar }
        .background { shortcuts }
        .sheet(item: $review, onDismiss: reviewClosed) { request in
            CleanerReviewSheet(service: service, title: "Review Files", items: request.items)
        }
        .onChange(of: service.space?.id) { _, _ in
            path = []
            focusID = nil
            hoveredID = nil
            basket = [:]
            memo.values = [:]
        }
    }

    // MARK: - Navigation

    /// The scan root followed by each folder entered, resolved against the current scan.
    private var trail: [SpaceNode] {
        guard let root = service.space else { return [] }
        var nodes = [root]
        for id in path {
            guard let next = nodes[nodes.count - 1].children.first(where: { $0.id == id && DiskMapCanvas.canOpen($0) }) else { break }
            nodes.append(next)
        }
        return nodes
    }

    private func focused(_ current: SpaceNode) -> SpaceNode? {
        current.children.first { $0.id == focusID }
    }

    private func open(_ node: SpaceNode) {
        guard DiskMapCanvas.canOpen(node), let current = trail.last else { return }
        let steps = DiskMapCanvas.chain(to: node.id, in: current)
        guard !steps.isEmpty else { return }
        path = trail.dropFirst().map(\.id) + steps.map(\.id)
        focusID = nil
        hoveredID = nil
    }

    /// Shows the folder `depth` levels below the scan root.
    private func show(depth: Int) {
        path = Array(trail.dropFirst().prefix(depth).map(\.id))
        focusID = nil
        hoveredID = nil
    }

    private func goUp() {
        guard trail.count > 1 else { return }
        show(depth: trail.count - 2)
    }

    private func move(_ step: Int, in items: [SpaceNode]) {
        guard !items.isEmpty else { return }
        guard let selected = focusID, let index = items.firstIndex(where: { $0.id == selected }) else {
            focusID = items[0].id
            return
        }
        focusID = items[min(max(index + step, 0), items.count - 1)].id
    }

    // MARK: - Removal basket

    private func removable(_ node: SpaceNode) -> Bool {
        guard !node.isAggregate else { return false }
        if let known = memo.values[node.id] { return known }
        let allowed = service.policy.check(DiskPath.userFacing(node.url), source: .largeFile) == nil
        memo.values[node.id] = allowed
        return allowed
    }

    private func toggle(_ node: SpaceNode) {
        if basket[node.id] != nil {
            basket[node.id] = nil
        } else if removable(node) {
            basket[node.id] = node
        }
    }

    private func reviewBasket() {
        let nodes = basket.values.filter { removable($0) }.sorted { $0.allocated > $1.allocated }
        guard !nodes.isEmpty else { return }
        Task {
            var items: [CleanableItem] = []
            for node in nodes {
                if let item = await CleanableItem.make(url: DiskPath.userFacing(node.url), source: .largeFile,
                                                       risk: .caution, sizer: DirectorySizer()) {
                    items.append(item)
                }
            }
            guard !items.isEmpty else { return }
            reviewBaseline = service.reports.first?.id
            review = ReviewRequest(items: items)
        }
    }

    /// If the review removed something, the map is out of date: count the disk again.
    private func reviewClosed() {
        guard service.reports.first?.id != reviewBaseline else { return }
        basket = [:]
        service.scanDisk(service.diskTarget)
    }

    // MARK: - Toolbar and shortcuts

    @ToolbarContentBuilder
    private var diskToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                Button("Home Folder") { service.scanDisk(.home) }
                Button(DiskTarget.startupDisk.title(home: home)) { service.scanDisk(.startupDisk) }
                Button("Choose Folder…") { chooseFolder() }
            } label: {
                Label(service.diskTarget.title(home: home), systemImage: "externaldrive")
            }
            Picker("View", selection: $mode) {
                Label("Sunburst", systemImage: "circle.circle").tag(DiskMapCanvas.Mode.sunburst)
                Label("Treemap", systemImage: "square.grid.2x2").tag(DiskMapCanvas.Mode.treemap)
            }
            .pickerStyle(.segmented)
            Button { goUp() } label: { Label("Enclosing Folder", systemImage: "arrow.up") }
                .keyboardShortcut(.upArrow, modifiers: .command)
                .disabled(trail.count < 2)
            Button { service.scanDisk(service.diskTarget) } label: {
                Label(service.space == nil ? "Scan" : "Scan Again", systemImage: "arrow.clockwise")
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(service.spacePhase.isRunning)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.directoryURL = home
        if panel.runModal() == .OK, let url = panel.url {
            service.scanDisk(.folder(url))
        }
    }

    /// Hidden buttons for shortcuts the toolbar does not carry: ⌘[ goes up, ⇧⌘R reveals the focused item.
    private var shortcuts: some View {
        HStack {
            Button("Enclosing Folder") { goUp() }
                .keyboardShortcut("[", modifiers: .command)
            Button("Reveal") {
                if let current = trail.last, let node = focused(current), !node.isAggregate {
                    CleanerLinks.reveal(node.url)
                }
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    // MARK: - Intro

    private var intro: some View {
        ContentUnavailableView {
            HeroOrb(kind: .disk, size: 120)
            Text("See What Fills Your Disk")
                .font(.title.weight(.bold))
                .foregroundStyle(.primary)
        } description: {
            Text("Scan your home folder or the whole disk. Large folders appear as bigger slices.")
        } actions: {
            Button("Scan Home Folder") { service.scanDisk(.home) }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            Button("Scan \(DiskTarget.startupDisk.title(home: home))") { service.scanDisk(.startupDisk) }
                .buttonStyle(.bordered)
        }
        .controlSize(.large)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { AreaPageBackground(tint: CleanerHeroKind.disk.tint) }
    }

    // MARK: - Page

    private func page(_ root: SpaceNode) -> some View {
        let crumbs = trail
        let current = crumbs.last ?? root
        return VStack(spacing: 0) {
            HStack(spacing: Look.Space.medium) {
                breadcrumb(crumbs)
                Spacer(minLength: Look.Space.medium)
                if service.spacePhase.isRunning {
                    CleanerPhaseView(phase: service.spacePhase, onCancel: { service.cancel() })
                        .frame(maxWidth: 360)
                }
            }
            .padding(.horizontal, PageMetrics.margin)
            .padding(.top, Look.Space.large)
            .padding(.bottom, Look.Space.medium)
            if let error = service.lastError {
                Text(error).font(.callout).foregroundStyle(Look.Status.error)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, PageMetrics.margin)
                    .padding(.bottom, Look.Space.small)
            }
            HStack(alignment: .top, spacing: 20) {
                SectionCard { folderList(current) }
                    .frame(width: 340)
                    .frame(maxHeight: .infinity)
                SectionCard { map(current).padding(Look.Space.large) }
                    .frame(maxHeight: .infinity)
            }
            .frame(maxHeight: .infinity)
            .padding(.horizontal, PageMetrics.margin)
            if let volume = service.volume, let scanned = service.space?.allocated {
                SectionCard {
                    DiskCapacityBar(breakdown: DiskBreakdown.make(volume: volume, scannedBytes: scanned))
                        .padding(PageMetrics.rowInset)
                }
                .padding(.horizontal, PageMetrics.margin)
                .padding(.top, Look.Space.large)
            }
            Spacer().frame(height: Look.Space.large)
            selectionBar
        }
        .background { AreaPageBackground(tint: CleanerHeroKind.disk.tint) }
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow]) { press in
            guard mapFocused else { return .ignored }
            move(press.key == .downArrow ? 1 : -1, in: current.children)
            return .handled
        }
        .onKeyPress(.rightArrow) {
            if mapFocused { move(1, in: current.children); return .handled }
            guard let node = focused(current), DiskMapCanvas.canOpen(node) else { return .ignored }
            open(node)
            return .handled
        }
        .onKeyPress(.return) {
            guard let node = focused(current), DiskMapCanvas.canOpen(node) else { return .ignored }
            open(node)
            return .handled
        }
        .onKeyPress(.space) {
            guard let node = focused(current), !node.isAggregate else { return .ignored }
            CleanerQuickLook.shared.show(node.url)
            return .handled
        }
        .onKeyPress(.delete) {
            guard crumbs.count > 1 else { return .ignored }
            goUp()
            return .handled
        }
    }

    private func breadcrumb(_ crumbs: [SpaceNode]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Look.Space.tight) {
                ForEach(Array(crumbs.enumerated()), id: \.element.id) { index, node in
                    if index > 0 {
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    let isCurrent = index == crumbs.count - 1
                    Button {
                        show(depth: index)
                    } label: {
                        if index == 0 {
                            Label(service.diskTarget.title(home: home), systemImage: "internaldrive")
                        } else {
                            Label(node.name, systemImage: isCurrent ? "folder.fill" : "folder")
                        }
                    }
                    .font(.callout.weight(isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? Color.primary : Color.secondary)
                    .buttonStyle(.plain)
                    .disabled(isCurrent)
                }
            }
            .padding(.horizontal, Look.Space.medium)
            .padding(.vertical, 6)
            .background(.quinary, in: Capsule())
        }
    }

    private func map(_ current: SpaceNode) -> some View {
        ZStack {
            DiskMapCanvas(current: current, mode: mode, focusID: focusID, basket: Set(basket.keys),
                          isRemovable: { removable($0) }, onOpen: { open($0) }, onToggle: { toggle($0) },
                          onFocus: { focusID = $0.id; mapFocused = true }, onUp: { goUp() },
                          hoveredID: $hoveredID)
                .id(current.id)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.92).combined(with: .opacity))
        }
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .smooth(duration: 0.35), value: current.id)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .focusable()
        .focused($mapFocused)
        .contextMenu {
            if let node = hoveredID.flatMap({ DiskMapCanvas.chain(to: $0, in: current).last }) ?? focused(current) {
                nodeMenu(node)
            }
        }
    }

    // MARK: - Folder list

    private func folderList(_ current: SpaceNode) -> some View {
        let largest = max(1, current.children.map(\.allocated).max() ?? 1)
        return VStack(spacing: 0) {
            HStack {
                Text(current.name)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Text(CleanerFormat.bytes(current.allocated))
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, PageMetrics.rowInset)
            .padding(.vertical, Look.Space.medium)
            Divider()
            List(selection: $focusID) {
                ForEach(Array(current.children.enumerated()), id: \.element.id) { index, node in
                    HStack(spacing: Look.Space.small) {
                        checkbox(node)
                        Group {
                            if node.isAggregate {
                                Image(systemName: "ellipsis.circle").foregroundStyle(.secondary)
                            } else {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: node.url.path)).resizable()
                            }
                        }
                        .frame(width: 20, height: 20)
                        .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(node.name).lineLimit(1).truncationMode(.middle)
                            GeometryReader { proxy in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(.quinary)
                                    Capsule().fill(node.isAggregate ? .gray : DiskPalette.color(index, depth: 1, scheme: scheme))
                                        .frame(width: max(3, proxy.size.width * CGFloat(Double(node.allocated) / Double(largest))))
                                }
                            }
                            .frame(height: 5)
                            if node.isRestricted {
                                Label("Needs Full Disk Access", systemImage: "lock.fill")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                        Text(CleanerFormat.bytes(node.allocated))
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                    .opacity(node.isAggregate ? 0.6 : 1)
                    .tag(node.id)
                    .contextMenu { nodeMenu(node) }
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: false))
            .scrollContentBackground(.hidden)
        }
    }

    @ViewBuilder
    private func checkbox(_ node: SpaceNode) -> some View {
        if node.isAggregate {
            Color.clear.frame(width: 18, height: 16).accessibilityHidden(true)
        } else if removable(node) {
            Toggle("Include \(node.name) in removal", isOn: Binding(
                get: { basket[node.id] != nil },
                set: { _ in toggle(node) }
            ))
            .labelsHidden()
            .toggleStyle(.checkbox)
            .frame(width: 18)
        } else {
            Image(systemName: "lock.fill")
                .foregroundStyle(.secondary)
                .frame(width: 18)
                .help("Ultra Mac does not remove this from the Disk Analyzer.")
                .accessibilityLabel("Cannot be removed here")
        }
    }

    @ViewBuilder
    private func nodeMenu(_ node: SpaceNode) -> some View {
        if DiskMapCanvas.canOpen(node) {
            Button("Open") { open(node) }
        }
        Button("Reveal in Finder") { CleanerLinks.reveal(node.url) }
            .disabled(node.isAggregate)
        Button("Quick Look") { CleanerQuickLook.shared.show(node.url) }
            .disabled(node.isAggregate)
        if removable(node) {
            Divider()
            Button(basket[node.id] == nil ? "Add to Removal List" : "Remove from Removal List") { toggle(node) }
        }
    }

    // MARK: - Footer

    private var selectionBar: some View {
        let bytes = basket.values.reduce(Int64(0)) { $0 + $1.allocated }
        let summary = basket.isEmpty
            ? "Nothing selected. Tick items in the list or click files on the map."
            : "\(CleanerFormat.count(basket.count, "item")) selected, \(CleanerFormat.bytes(bytes))"
        return SelectionBar(summary: summary) {
            Button("Clear") { basket = [:] }
                .disabled(basket.isEmpty)
            Button("Review and Remove…") { reviewBasket() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(basket.isEmpty)
        }
    }
}
