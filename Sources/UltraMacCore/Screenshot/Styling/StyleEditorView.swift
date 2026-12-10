import AppKit
import SwiftUI

/// The style editor: a live preview beside the style's settings.
struct StyleEditorView: View {
    @Bindable var model: StyleEditorModel
    var save: () -> Void
    var done: () -> Void

    private enum BackdropKind: Hashable {
        case none, color, gradient, wallpaper, blur
    }

    private enum Naming {
        case new, rename
    }

    @State private var naming: Naming?
    @State private var name = ""
    @State private var confirmsDelete = false

    private static let swatches: [[RGBA]] = [
        [RGBA(r: 0.36, g: 0.45, b: 0.95), RGBA(r: 0.72, g: 0.40, b: 0.90)],
        [RGBA(r: 0.99, g: 0.56, b: 0.36), RGBA(r: 0.93, g: 0.30, b: 0.55)],
        [RGBA(r: 0.16, g: 0.72, b: 0.70), RGBA(r: 0.17, g: 0.42, b: 0.80)],
        [RGBA(r: 0.62, g: 0.84, b: 0.40), RGBA(r: 0.15, g: 0.60, b: 0.52)],
        [RGBA(r: 0.98, g: 0.84, b: 0.40), RGBA(r: 0.96, g: 0.50, b: 0.28)],
        [RGBA(r: 0.18, g: 0.20, b: 0.28), RGBA(r: 0.38, g: 0.34, b: 0.52)],
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                previewPane
                Divider()
                inspector
                    .frame(width: 360)
            }
            Divider()
            footer
        }
        .frame(minWidth: 860, minHeight: 560)
        // Escape finishes too, as in the capture editor, so edits are not lost.
        .background {
            Button("Close", action: done)
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .accessibilityHidden(true)
        }
        .alert(naming == .rename ? "Rename Style" : "Save as New Style", isPresented: Binding(
            get: { naming != nil }, set: { if !$0 { naming = nil } }
        ), presenting: naming) { purpose in
            TextField("Name", text: $name)
            Button(purpose == .rename ? "Rename" : "Save") {
                switch purpose {
                case .new: model.saveAsNew(named: name)
                case .rename: model.rename(to: name)
                }
            }
            .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete the style “\(model.draft.name)”?", isPresented: $confirmsDelete) {
            Button("Delete", role: .destructive) { model.delete() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You can’t undo this.")
        }
    }

    // MARK: Preview

    private var previewPane: some View {
        ZStack {
            if let preview = model.preview {
                Image(decorative: preview, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .background { if model.draft.backdrop == Backdrop.none { Checkerboard() } }
                    .accessibilityLabel("Preview of the styled screenshot")
            } else if model.renderFailed {
                Text("This style can’t be drawn at this size.")
                    .foregroundStyle(.secondary)
            }
            if model.isSlow {
                ProgressView()
                    .padding(12)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Look.Radius.tile))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack {
            if let status = model.status {
                Text(status).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button("Copy", action: copy)
                .keyboardShortcut("c")
                .disabled(model.isExporting)
            Button("Save…", action: save)
                .keyboardShortcut("s")
                .disabled(model.isExporting)
            Button("Done", action: done)
                .keyboardShortcut(.defaultAction)
        }
        .padding(12)
    }

    private func copy() {
        // Command-C with text selected in a field still copies the text.
        if NSApp.currentEvent?.type == .keyDown,
           let field = NSApp.keyWindow?.firstResponder as? NSTextView, field.selectedRange().length > 0 {
            field.copy(nil)
            return
        }
        model.copy()
    }

    // MARK: Inspector

    private var inspector: some View {
        Form {
            styleSection
            backgroundSection
            layoutSection
            exportSection
        }
        .formStyle(.grouped)
    }

    private var styleSection: some View {
        Section("Style") {
            HStack {
                Picker("Style", selection: Binding<UUID?>(
                    get: { model.isUnsaved ? nil : model.selectedID },
                    set: { if let id = $0 { model.select(id) } }
                )) {
                    if model.isUnsaved {
                        Text("Unsaved Style").tag(UUID?.none)
                    }
                    ForEach(model.store.styles) { style in
                        Text(style.name).tag(UUID?.some(style.id))
                    }
                }
                Menu {
                    Button("Save as New Style…") {
                        name = "\(model.draft.name) Copy"
                        naming = .new
                    }
                    Button("Rename…") {
                        name = model.draft.name
                        naming = .rename
                    }
                    .disabled(model.isBuiltInSelected)
                    Button("Delete…", role: .destructive) { confirmsDelete = true }
                        .disabled(model.isBuiltInSelected)
                    Divider()
                    Toggle("Use Automatically After Capture", isOn: $model.usesAutomatically)
                        .disabled(model.isUnsaved)
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                        .labelStyle(.iconOnly)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More")
            }
            if model.isUnsaved {
                Text("Built-in styles don’t change. Choose Save as New Style to keep this one.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var backdropKind: Binding<BackdropKind> {
        Binding(
            get: {
                switch model.draft.backdrop {
                case .none: .none
                case .solid: .color
                case .gradient: .gradient
                case .wallpaper: .wallpaper
                case .blurred: .blur
                }
            },
            set: { kind in
                model.draft.backdrop = switch kind {
                case .none: Backdrop.none
                case .color: .solid(model.lastColor)
                case .gradient: .gradient(model.lastStops, angleDegrees: model.lastAngle)
                case .wallpaper: .wallpaper
                case .blur: .blurred
                }
            }
        )
    }

    private var backgroundSection: some View {
        Section("Background") {
            Picker("Background", selection: backdropKind) {
                Text("None").tag(BackdropKind.none)
                Text("Color").tag(BackdropKind.color)
                Text("Gradient").tag(BackdropKind.gradient)
                Text("Wallpaper").tag(BackdropKind.wallpaper)
                Text("Blur").tag(BackdropKind.blur)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            switch model.draft.backdrop {
            case .solid(let color):
                ColorPicker("Color", selection: Binding(
                    get: { Color(color) },
                    set: { model.draft.backdrop = .solid(RGBA($0)) }
                ), supportsOpacity: false)
            case .gradient(let stops, let angle):
                gradientControls(stops: stops, angle: angle)
            case .wallpaper:
                if model.wallpaperFailed {
                    Text("Could not read the wallpaper")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            case .none, .blurred:
                EmptyView()
            }
        }
    }

    @ViewBuilder
    private func gradientControls(stops: [RGBA], angle: Double) -> some View {
        HStack(spacing: 8) {
            ForEach(Self.swatches.indices, id: \.self) { index in
                let swatch = Self.swatches[index]
                Button {
                    model.draft.backdrop = .gradient(swatch, angleDegrees: angle)
                } label: {
                    Circle()
                        .fill(LinearGradient(colors: swatch.map { Color($0) }, startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 24, height: 24)
                        .overlay {
                            Circle().strokeBorder(Color.primary.opacity(stops == swatch ? 0.8 : 0.15), lineWidth: stops == swatch ? 2 : 1)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Gradient \(index + 1)")
                .accessibilityAddTraits(stops == swatch ? .isSelected : [])
            }
        }
        ForEach(stops.indices, id: \.self) { index in
            ColorPicker("Color \(index + 1)", selection: Binding(
                get: { Color(stops[index]) },
                set: { value in
                    var changed = stops
                    changed[index] = RGBA(value)
                    model.draft.backdrop = .gradient(changed, angleDegrees: angle)
                }
            ), supportsOpacity: false)
        }
        if stops.count < 3 {
            Button("Add Color") {
                model.draft.backdrop = .gradient(stops + [stops.last ?? .white], angleDegrees: angle)
            }
        } else {
            Button("Remove Color") {
                model.draft.backdrop = .gradient(Array(stops.dropLast()), angleDegrees: angle)
            }
        }
        Slider(value: Binding(
            get: { angle },
            set: { model.draft.backdrop = .gradient(stops, angleDegrees: $0) }
        ), in: 0...360) {
            Text("Angle")
        }
    }

    private var layoutSection: some View {
        Section("Layout") {
            Slider(value: $model.draft.padding, in: 0...0.5) { Text("Padding") }
            Slider(value: $model.draft.cornerRadius, in: 0...48) { Text("Corners") }
            Slider(value: $model.draft.shadow, in: 0...1) { Text("Shadow") }
            Picker("Frame", selection: $model.draft.frame) {
                ForEach(ShotFrame.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            if model.draft.frame == .browserLight || model.draft.frame == .browserDark {
                TextField("Page title", text: $model.draft.browserTitle)
            }
            canvasControls
            if model.images.count > 1 {
                Picker("Arrangement", selection: $model.draft.layout) {
                    ForEach(MultiLayout.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Slider(value: $model.draft.spacing, in: 0...0.2) { Text("Spacing") }
            }
        }
    }

    /// The preset's position in the list, or -1 for a custom size.
    private var canvasChoice: Binding<Int> {
        Binding(
            get: {
                if model.isCustomCanvas { return -1 }
                return CanvasSize.presets.firstIndex { $0.size == model.draft.canvas } ?? -1
            },
            set: { index in
                model.isCustomCanvas = index < 0
                if index >= 0 {
                    model.draft.canvas = CanvasSize.presets[index].size
                } else if case .pixels = model.draft.canvas {
                    // Starts from the size already chosen.
                } else {
                    model.draft.canvas = .pixels(width: 1600, height: 900)
                }
            }
        )
    }

    @ViewBuilder
    private var canvasControls: some View {
        Picker("Canvas", selection: canvasChoice) {
            ForEach(CanvasSize.presets.indices, id: \.self) { index in
                Text(CanvasSize.presets[index].title).tag(index)
            }
            Divider()
            Text("Custom…").tag(-1)
        }
        if model.isCustomCanvas, case .pixels(let width, let height) = model.draft.canvas {
            TextField("Width (pixels)", value: Binding(
                get: { width },
                set: { model.draft.canvas = .pixels(width: Self.side($0), height: height) }
            ), format: .number.grouping(.never))
            TextField("Height (pixels)", value: Binding(
                get: { height },
                set: { model.draft.canvas = .pixels(width: width, height: Self.side($0)) }
            ), format: .number.grouping(.never))
        }
    }

    private static func side(_ value: Int) -> Int {
        min(max(value, 16), 16_384)
    }

    private var exportSection: some View {
        @Bindable var store = model.store
        return Section("Export") {
            Picker("Format", selection: $store.exportOptions.format) {
                Text("PNG").tag(ExportOptions.Format.png)
                Text("JPEG").tag(ExportOptions.Format.jpeg)
            }
            if store.exportOptions.format == .jpeg {
                Slider(value: $store.exportOptions.jpegQuality, in: 0.3...1) { Text("JPEG quality") }
            }
            Picker("Size", selection: $model.sizeChoice) {
                Text("Original").tag(StyleEditorModel.SizeChoice.original)
                Text("Width…").tag(StyleEditorModel.SizeChoice.width)
                Text("Long Edge…").tag(StyleEditorModel.SizeChoice.longEdge)
                ForEach(1...3, id: \.self) { multiple in
                    Text("\(multiple)×").tag(StyleEditorModel.SizeChoice.multiple(multiple))
                }
            }
            switch store.exportOptions.size {
            case .width(let pixels):
                TextField("Width (pixels)", value: Binding(
                    get: { pixels }, set: { store.exportOptions.size = .width(Self.side($0)) }
                ), format: .number.grouping(.never))
            case .longEdge(let pixels):
                TextField("Long edge (pixels)", value: Binding(
                    get: { pixels }, set: { store.exportOptions.size = .longEdge(Self.side($0)) }
                ), format: .number.grouping(.never))
            case .original, .scale:
                EmptyView()
            }
        }
    }
}

/// The gray squares that stand for transparency.
private struct Checkerboard: View {
    var body: some View {
        Canvas { context, size in
            let side: CGFloat = 10
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            for row in 0..<Int((size.height / side).rounded(.up)) {
                for column in 0..<Int((size.width / side).rounded(.up)) where (row + column) % 2 == 1 {
                    let square = CGRect(x: CGFloat(column) * side, y: CGFloat(row) * side, width: side, height: side)
                    context.fill(Path(square.intersection(CGRect(origin: .zero, size: size))), with: .color(.gray.opacity(0.3)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

private extension Color {
    init(_ color: RGBA) {
        self.init(.sRGB, red: color.r, green: color.g, blue: color.b, opacity: color.a)
    }
}

private extension RGBA {
    init(_ color: Color) {
        let converted = NSColor(color).usingColorSpace(.sRGB) ?? .white
        self.init(
            r: Double(converted.redComponent), g: Double(converted.greenComponent),
            b: Double(converted.blueComponent), a: Double(converted.alphaComponent)
        )
    }
}
