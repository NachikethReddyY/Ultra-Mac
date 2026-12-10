import SwiftUI

struct EmojiPanelView: View {
    @Bindable var model: EmojiPanelModel

    static let columnCount = 8
    static let spacing: CGFloat = 8
    static let inset: CGFloat = 12

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.5)
            Group {
                if let gifs {
                    GIFGridView(model: gifs)
                } else if model.sections.isEmpty {
                    emptyState.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    grid
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let gifs { gifFooter(gifs) } else { footer }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
    }

    /// The GIF model while GIF mode is showing.
    private var gifs: GIFPanelModel? { model.mode == .gifs ? model.gifs : nil }

    private var header: some View {
        HStack(spacing: 10) {
            Button {
                if gifs != nil { show(.emoji) } else { model.close() }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel(gifs != nil ? "Back to Emoji" : "Close")
            PanelSearchField(
                text: model.query,
                placeholder: gifs?.searchPlaceholder ?? "Search Emoji & Symbols…",
                onChange: { model.query = $0 },
                registerFocus: { model.focusSearch = $0 },
                plain: true
            )
            if gifs == nil { categoryPicker }
        }
        .padding(.horizontal, 16)
        .frame(height: 58)
    }

    private func show(_ mode: PickerMode) {
        model.mode = mode
        model.restoreCursor()
    }

    private var categoryPicker: some View {
        Picker("Category", selection: $model.category) {
            Text("All Categories").tag(Optional<EmojiCategory>.none)
            Divider()
            ForEach(EmojiCategory.allCases.filter(\.isEmoji), id: \.self) { category in
                Text(category.title).tag(Optional(category))
            }
            Divider()
            ForEach(EmojiCategory.allCases.filter { !$0.isEmoji }, id: \.self) { category in
                Text(category.title).tag(Optional(category))
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
    }

    private var grid: some View {
        GeometryReader { geometry in
            let count = Self.columnCount
            let side = Self.side(width: geometry.size.width, columns: count)
            ScrollViewReader { scroller in
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(side), spacing: Self.spacing), count: count), alignment: .leading, spacing: Self.spacing) {
                        ForEach(Array(model.sections.enumerated()), id: \.element.id) { sectionIndex, section in
                            Section {
                                ForEach(Array(section.records.enumerated()), id: \.element.id) { recordIndex, record in
                                    let index = model.sections.prefix(sectionIndex).reduce(0) { $0 + $1.records.count } + recordIndex
                                    cell(record, index: index, side: side)
                                        .id(cellID(section.id, record))
                                }
                            } header: {
                                HStack(spacing: 8) {
                                    Text(section.title).fontWeight(.semibold)
                                    Text("\(section.records.count)").foregroundStyle(.tertiary)
                                }
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 6)
                                .accessibilityElement(children: .combine)
                                .accessibilityAddTraits(.isHeader)
                            }
                        }
                    }
                    .padding(.horizontal, Self.inset)
                    .padding(.vertical, 6)
                }
                .onAppear { model.columns = count }
                .onChange(of: model.selection.index) { _, _ in
                    if let id = selectedCellID { scroller.scrollTo(id) }
                }
                .onChange(of: model.query) { _, _ in
                    if let id = selectedCellID { scroller.scrollTo(id, anchor: .bottom) }
                }
            }
        }
    }

    /// The edge of a square tile when `columns` of them fill the width.
    static func side(width: CGFloat, columns: Int) -> CGFloat {
        max(1, floor((width - 2 * inset - CGFloat(columns - 1) * spacing) / CGFloat(columns)))
    }

    private func cellID(_ section: String, _ record: EmojiRecord) -> String {
        "\(section)/\(record.id)"
    }

    private var selectedCellID: String? {
        var index = model.selection.index
        for section in model.sections {
            if index < section.records.count { return cellID(section.id, section.records[index]) }
            index -= section.records.count
        }
        return nil
    }

    private func cell(_ record: EmojiRecord, index: Int, side: CGFloat) -> some View {
        let selected = index == model.selection.index
        return Text(record.character)
            .font(.system(size: side * 0.5))
            .minimumScaleFactor(0.4)
            .lineLimit(1)
            .frame(width: side, height: side)
            .lookTile(selected: selected)
            .onTapGesture { model.select(index: index) }
            .simultaneousGesture(TapGesture(count: 2).onEnded { model.perform(.paste, on: record) })
            .contextMenu { EmojiContextMenu(record: record, model: model) }
            .accessibilityLabel(record.displayName)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { model.select(index: index) }
            .accessibilityAction(named: "Paste") { model.perform(.paste, on: record) }
    }

    @ViewBuilder
    private var emptyState: some View {
        if !model.query.isEmpty {
            VStack(spacing: 12) {
                ContentUnavailableView.search(text: model.query)
                switch model.suggestion {
                case .idle, .none:
                    if model.suggestion == .none {
                        Text("No suggestions").font(.subheadline).foregroundStyle(.secondary)
                    }
                    if let message = EmojiSuggestions.message(for: .current) {
                        Text(message).font(.subheadline).foregroundStyle(.secondary)
                    } else if model.canSuggest {
                        Button("Suggest with Apple Intelligence") { model.suggestNow() }
                    }
                case .thinking:
                    ProgressView("Asking Apple Intelligence…")
                case .unavailable(let message):
                    Text(message).font(.subheadline).foregroundStyle(.secondary)
                case .found: EmptyView()
                }
            }
        } else {
            ContentUnavailableView("No Emoji or Symbols", systemImage: "face.smiling")
        }
    }

    private var footer: some View {
        footerBar(canAct: model.selected != nil, other: .gifs) {
            Image(systemName: "face.smiling").foregroundStyle(.secondary).accessibilityHidden(true)
            Text(model.selected?.displayName ?? "Emoji & Symbols").lineLimit(1)
            if model.suggestion == .thinking {
                ProgressView().controlSize(.small).accessibilityLabel("Asking Apple Intelligence")
            }
        } paste: {
            model.perform(.paste)
        }
    }

    private func gifFooter(_ gifs: GIFPanelModel) -> some View {
        footerBar(canAct: gifs.selected != nil, other: .emoji) {
            if gifs.isPreparing {
                ProgressView().controlSize(.small)
                Text("Preparing… esc cancels").lineLimit(1)
            } else if let notice = gifs.notice {
                Text(notice).foregroundStyle(Look.Status.error).lineLimit(2)
            } else if gifs.pageFailed {
                Text("Couldn't load more.").lineLimit(1)
                Button("Try Again") { gifs.retry() }
            }
            Text(gifs.attribution)
                .foregroundStyle(.secondary)
                .fixedSize()
        } paste: {
            model.perform(.paste)
        }
    }

    /// Two floating capsules: what is selected, and what the keys do.
    private func footerBar(
        canAct: Bool,
        other: PickerMode,
        @ViewBuilder status: () -> some View,
        paste: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            capsule { status() }
            Spacer(minLength: 0)
            capsule {
                if canAct {
                    footerButton(model.pasteTarget.map { "Paste to \($0)" } ?? "Paste", keys: ["↩"], action: paste)
                }
                if model.gifs != nil {
                    footerButton(other == .gifs ? "GIFs" : "Emoji", keys: ["⌘", other == .gifs ? "2" : "1"]) { show(other) }
                        .fixedSize()
                }
                if canAct {
                    footerButton("Actions", keys: ["⌘", "K"]) { model.showActions() }
                        .fixedSize()
                }
            }
            .layoutPriority(1)
        }
        .font(.subheadline.weight(.medium))
        .padding(10)
    }

    private func capsule(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 12) { content() }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(.thickMaterial, in: Capsule())
            .overlay { Capsule().strokeBorder(Color.primary.opacity(0.1)) }
    }

    private func footerButton(_ title: String, keys: [String], action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title).lineLimit(1).truncationMode(.tail).padding(.trailing, 2)
                ForEach(keys, id: \.self) { key in
                    Text(key)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 18, minHeight: 18)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: Look.Radius.row))
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
