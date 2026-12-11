import AppKit
import ImageIO
import SwiftUI

/// What the search window can do with a shot. The module supplies these, so the
/// window does not need to know about the pasteboard, the editor or the line.
struct LibraryActions {
    var copyImage: (URL) -> Void
    var copyText: (LibraryShot) -> Void
    var openInEditor: (URL) -> Void
}

@MainActor
@Observable
final class ScreenshotSearchModel {
    let library: ScreenshotLibrary
    var query = "" {
        didSet { scheduleSearch() }
    }
    private(set) var hits: [LibraryHit] = []
    var selection: LibraryHit.ID?
    private(set) var total = 0
    private var searchTask: Task<Void, Never>?

    init(library: ScreenshotLibrary) {
        self.library = library
    }

    var selectedHit: LibraryHit? {
        hits.first { $0.id == selection } ?? hits.first
    }

    func refresh() {
        searchTask?.cancel()
        runSearch(query)
    }

    private func scheduleSearch() {
        searchTask?.cancel()
        let query = query
        searchTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            self?.runSearch(query)
        }
    }

    private func runSearch(_ query: String) {
        let library = library
        Task { @MainActor [weak self] in
            let result = await Task.detached(priority: .userInitiated) { () -> ([LibraryHit], Int) in
                let hits = (try? library.search(query)) ?? []
                // A shot whose file is gone (trashed from the line) is left out.
                let present = hits.filter { FileManager.default.fileExists(atPath: library.url(for: $0.shot).path) }
                return (present, (try? library.count()) ?? 0)
            }.value
            guard let self, query == self.query else { return }
            hits = result.0
            total = result.1
            if !hits.contains(where: { $0.id == selection }) { selection = hits.first?.id }
        }
    }

    func moveSelection(by offset: Int) {
        guard !hits.isEmpty else { return }
        let current = hits.firstIndex { $0.id == selection } ?? 0
        selection = hits[min(max(current + offset, 0), hits.count - 1)].id
    }

    func delete(_ hit: LibraryHit) {
        try? library.delete(hit.shot)
        refresh()
    }
}

/// The library's search window. Type to search the text in every screenshot.
/// Return copies the image, ⌘⇧C its text, ⌘E opens it in the editor.
@MainActor
final class ScreenshotSearchController {
    private var panel: NSPanel?
    private var model: ScreenshotSearchModel?

    func show(library: ScreenshotLibrary, actions: LibraryActions) {
        if let panel, let model {
            model.refresh()
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let model = ScreenshotSearchModel(library: library)
        let view = ScreenshotSearchView(model: model, actions: actions) { [weak self] in self?.close() }
        let host = NSHostingController(rootView: view)
        let panel = NSPanel(contentViewController: host)
        panel.styleMask = [.titled, .closable, .resizable, .fullSizeContentView]
        panel.titlebarAppearsTransparent = true
        panel.title = "Search Screenshots"
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.setContentSize(NSSize(width: 860, height: 600))
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.panel = panel
        self.model = model
        model.refresh()
    }

    func close() {
        panel?.orderOut(nil)
    }
}

private struct ScreenshotSearchView: View {
    @Bindable var model: ScreenshotSearchModel
    let actions: LibraryActions
    let close: () -> Void
    @FocusState private var fieldFocused: Bool

    private let columns = [GridItem(.adaptive(minimum: 190, maximum: 260), spacing: 14)]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search text in screenshots", text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($fieldFocused)
                    .onSubmit(copySelected)
                    .onKeyPress(.downArrow) { model.moveSelection(by: 1); return .handled }
                    .onKeyPress(.upArrow) { model.moveSelection(by: -1); return .handled }
                    .onKeyPress(.escape) { close(); return .handled }
                Text(countLabel).font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .padding(.top, 18)
            Divider()
            content
            Divider()
            footer
        }
        .frame(minWidth: 560, minHeight: 380)
        .onAppear { fieldFocused = true }
    }

    private var countLabel: String {
        model.query.isEmpty ? "\(model.total) screenshots" : "\(model.hits.count) found"
    }

    @ViewBuilder
    private var content: some View {
        if model.hits.isEmpty {
            ContentUnavailableView(
                model.total == 0 ? "No screenshots yet" : "No matches",
                systemImage: "text.magnifyingglass",
                description: Text(model.total == 0
                    ? "Every capture is kept here with its text, so you can find it by what it shows."
                    : "Nothing in your screenshots matches “\(model.query)”.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(model.hits) { hit in
                            card(hit).id(hit.id)
                        }
                    }
                    .padding(16)
                }
                .onChange(of: model.selection) { _, id in
                    if let id { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) } }
                }
            }
        }
    }

    private func card(_ hit: LibraryHit) -> some View {
        let selected = hit.id == model.selectedHit?.id
        let url = model.library.url(for: hit.shot)
        return VStack(alignment: .leading, spacing: 6) {
            LibraryThumbnail(url: url)
                .frame(height: 130)
                .frame(maxWidth: .infinity)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: Look.Radius.row, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: Look.Radius.row, style: .continuous))
            Text(hit.snippet ?? hit.shot.summary ?? firstLine(hit.shot) ?? "No text")
                .font(.caption)
                .lineLimit(2)
                .foregroundStyle(hit.snippet == nil && hit.shot.ocrText.isEmpty ? .secondary : .primary)
            Text(subtitle(hit.shot))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(Look.Space.small)
        .background(
            RoundedRectangle(cornerRadius: Look.Radius.tile, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.22) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Look.Radius.tile, style: .continuous)
                .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 2)
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { model.selection = hit.id; copySelected() }
        .onTapGesture { model.selection = hit.id }
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .contextMenu {
            Button("Copy Image") { actions.copyImage(url); close() }
            Button("Copy Text") { actions.copyText(hit.shot); close() }
                .disabled(hit.shot.copyableText.isEmpty)
            Button("Open in Editor") { actions.openInEditor(url); close() }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Divider()
            Button("Delete", role: .destructive) { model.delete(hit) }
        }
    }

    private var footer: some View {
        HStack(spacing: 14) {
            hint("Return", "Copy image")
            hint("⌘⇧C", "Copy text")
            hint("⌘E", "Edit")
            hint("⌘R", "Show in Finder")
            Spacer()
            Button("Copy Text") {
                if let hit = model.selectedHit { actions.copyText(hit.shot); close() }
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .disabled(model.selectedHit?.shot.copyableText.isEmpty ?? true)
            Button("Edit") {
                if let hit = model.selectedHit { actions.openInEditor(model.library.url(for: hit.shot)); close() }
            }
            .keyboardShortcut("e", modifiers: .command)
            .disabled(model.selectedHit == nil)
            Button("Show in Finder") {
                if let hit = model.selectedHit {
                    NSWorkspace.shared.activateFileViewerSelecting([model.library.url(for: hit.shot)])
                }
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(model.selectedHit == nil)
        }
        .font(.caption)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func hint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(key).fontWeight(.semibold)
            Text(label).foregroundStyle(.secondary)
        }
    }

    private func copySelected() {
        guard let hit = model.selectedHit else { return }
        actions.copyImage(model.library.url(for: hit.shot))
        close()
    }

    private func firstLine(_ shot: LibraryShot) -> String? {
        shot.ocrText.split(separator: "\n").first.map(String.init)
    }

    private func subtitle(_ shot: LibraryShot) -> String {
        let date = shot.createdAt.formatted(date: .abbreviated, time: .shortened)
        return [shot.appName, date].compactMap { $0 }.joined(separator: " · ")
    }
}

/// A thumbnail read from the file off the main thread, cached by path.
private struct LibraryThumbnail: View {
    let url: URL
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task(id: url) {
            if let cached = ThumbnailCache.shared.object(forKey: url as NSURL) {
                image = cached
                return
            }
            let url = url
            let cg = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 520,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                ]
                return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            }.value
            guard let cg else { return }
            let thumb = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            ThumbnailCache.shared.setObject(thumb, forKey: url as NSURL)
            image = thumb
        }
    }
}

@MainActor
private enum ThumbnailCache {
    static let shared: NSCache<NSURL, NSImage> = {
        let cache = NSCache<NSURL, NSImage>()
        cache.countLimit = 400
        return cache
    }()
}
