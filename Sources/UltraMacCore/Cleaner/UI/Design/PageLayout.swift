import AppKit
import SwiftUI

/// Layout numbers for the Cleaner's area pages. Only these, never ad hoc values.
enum PageMetrics {
    static let readableWidth: CGFloat = 920
    static let margin: CGFloat = 24
    static let topMargin: CGFloat = 20
    static let bottomMargin: CGFloat = 32
    static let sectionSpacing: CGFloat = 28
    static let headerGap: CGFloat = 8
    static let cardRadius: CGFloat = 12
    static let rowInset: CGFloat = 16
    static let rowVertical: CGFloat = 10
    static let rowHeight: CGFloat = 44
    static let richRowHeight: CGFloat = 52
    static let icon: CGFloat = 28
    static let indent: CGFloat = 24
    /// A row divider starts under the row's text: inset + icon + gap.
    static let dividerInset: CGFloat = rowInset + icon + Look.Space.medium
}

/// A scrolling area page: a centered column of at most `maxWidth` on a soft tint wash.
struct AreaPage<Content: View>: View {
    let kind: CleanerHeroKind
    var maxWidth: CGFloat = PageMetrics.readableWidth
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: PageMetrics.sectionSpacing) {
                content()
            }
            .frame(maxWidth: maxWidth, alignment: .leading)
            .padding(.horizontal, PageMetrics.margin)
            .padding(.top, PageMetrics.topMargin)
            .padding(.bottom, PageMetrics.bottomMargin)
            .frame(maxWidth: .infinity)
        }
        .background { AreaPageBackground(tint: kind.tint) }
    }
}

/// The page's tint wash: strongest at the top, gone by the middle.
struct AreaPageBackground: View {
    let tint: Color

    var body: some View {
        LinearGradient(colors: [tint.opacity(0.09), tint.opacity(0)], startPoint: .top, endPoint: .center)
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

/// A rounded container for rows. `lazy` builds rows as they scroll in, for long lists.
struct SectionCard<Content: View>: View {
    var lazy = false
    @ViewBuilder let content: () -> Content

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PageMetrics.cardRadius, style: .continuous)
        Group {
            if lazy {
                LazyVStack(alignment: .leading, spacing: 0, content: content)
            } else {
                VStack(alignment: .leading, spacing: 0, content: content)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quinary, in: shape)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(Color(nsColor: .separatorColor).opacity(contrast == .increased ? 1 : 0.6),
                               lineWidth: contrast == .increased ? 1 : 0.5)
        }
    }
}

/// A section title with an optional symbol, subtitle, collapse chevron and trailing accessory.
struct SectionHeader<Accessory: View>: View {
    let title: String
    var subtitle: String?
    var systemImage: String?
    var tint: Color = .secondary
    var isExpanded: Binding<Bool>?
    @ViewBuilder let accessory: () -> Accessory

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .center, spacing: Look.Space.small) {
            if let isExpanded {
                Button {
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) { isExpanded.wrappedValue.toggle() }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded.wrappedValue ? 90 : 0))
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isExpanded.wrappedValue ? "Hide \(title)" : "Show \(title)")
            }
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.title3)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            Spacer(minLength: Look.Space.medium)
            accessory()
        }
        .padding(.horizontal, Look.Space.tight)
    }
}

extension SectionHeader where Accessory == EmptyView {
    init(title: String, subtitle: String? = nil, systemImage: String? = nil, tint: Color = .secondary,
         isExpanded: Binding<Bool>? = nil) {
        self.init(title: title, subtitle: subtitle, systemImage: systemImage, tint: tint,
                  isExpanded: isExpanded, accessory: { EmptyView() })
    }
}

/// Explanatory text under a section card.
struct SectionFooter<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, PageMetrics.rowInset)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension SectionFooter where Content == Text {
    init(_ text: String) {
        self.init { Text(text) }
    }
}

/// Header, card and optional footer: the standard section of an area page.
/// Named `AreaSection` because `CleanerSection` is already the Cleaner's section enum.
struct AreaSection<Accessory: View, Content: View>: View {
    let title: String
    var subtitle: String?
    var systemImage: String?
    var tint: Color = .secondary
    var footer: String?
    var lazy = false
    @ViewBuilder let accessory: () -> Accessory
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: PageMetrics.headerGap) {
            SectionHeader(title: title, subtitle: subtitle, systemImage: systemImage, tint: tint,
                          accessory: accessory)
            SectionCard(lazy: lazy, content: content)
            if let footer {
                SectionFooter(footer)
            }
        }
    }
}

extension AreaSection where Accessory == EmptyView {
    init(title: String, subtitle: String? = nil, systemImage: String? = nil, tint: Color = .secondary,
         footer: String? = nil, lazy: Bool = false, @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, subtitle: subtitle, systemImage: systemImage, tint: tint, footer: footer,
                  lazy: lazy, accessory: { EmptyView() }, content: content)
    }
}

/// Rows of a card with a divider above every row but the first.
struct CardRows<Data: RandomAccessCollection, Row: View>: View where Data.Element: Identifiable {
    let data: Data
    let dividerInset: CGFloat
    let row: (Data.Element) -> Row

    init(_ data: Data, dividerInset: CGFloat = PageMetrics.dividerInset,
         @ViewBuilder row: @escaping (Data.Element) -> Row) {
        self.data = data
        self.dividerInset = dividerInset
        self.row = row
    }

    var body: some View {
        ForEach(Array(data.enumerated()), id: \.element.id) { index, element in
            row(element)
                .overlay(alignment: .top) {
                    if index > 0 {
                        Divider().padding(.leading, dividerInset)
                    }
                }
        }
    }
}

/// The hover and selection fill behind a row.
struct RowHighlight: View {
    var isSelected = false
    var isHovered = false

    var body: some View {
        if isSelected {
            Color.accentColor.opacity(0.16)
        } else if isHovered {
            Color.primary.opacity(0.04)
        } else {
            Color.clear
        }
    }
}

/// A standard row: leading accessories, title, up to two secondary lines, trailing content.
struct CleanerRow<Leading: View, Trailing: View>: View {
    let title: String
    var subtitle: String?
    var detail: String?
    var titleFont: Font = .body
    var subtitleLines = 1
    var isSelected = false
    var isDimmed = false
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        HStack(alignment: .center, spacing: Look.Space.medium) {
            leading()
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(titleFont)
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(subtitleLines)
                        .truncationMode(.middle)
                }
                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                }
            }
            .accessibilityElement(children: .combine)
            .layoutPriority(1)
            Spacer(minLength: Look.Space.medium)
            trailing()
        }
        .padding(.horizontal, PageMetrics.rowInset)
        .padding(.vertical, PageMetrics.rowVertical)
        .frame(maxWidth: .infinity,
               minHeight: subtitle == nil ? PageMetrics.rowHeight : PageMetrics.richRowHeight,
               alignment: .leading)
        .opacity(isDimmed ? 0.65 : 1)
        .background { RowHighlight(isSelected: isSelected, isHovered: hovered) }
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
    }
}

extension CleanerRow where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, detail: String? = nil, titleFont: Font = .body,
         subtitleLines: Int = 1, isSelected: Bool = false, isDimmed: Bool = false,
         @ViewBuilder leading: @escaping () -> Leading) {
        self.init(title: title, subtitle: subtitle, detail: detail, titleFont: titleFont,
                  subtitleLines: subtitleLines, isSelected: isSelected, isDimmed: isDimmed,
                  leading: leading, trailing: { EmptyView() })
    }
}

/// A row's icon: a file's Finder icon, or an SF Symbol on a tinted rounded tile.
struct RowIcon: View {
    enum Source {
        case file(URL)
        case symbol(String, Color)
    }

    let source: Source
    let size: CGFloat

    init(_ source: Source, size: CGFloat = PageMetrics.icon) {
        self.source = source
        self.size = size
    }

    var body: some View {
        Group {
            switch source {
            case .file(let url):
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
                    .interpolation(.high)
            case .symbol(let name, let tint):
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                        .fill(tint.opacity(0.15))
                    Image(systemName: name)
                        .font(size >= 36 ? .title3 : .body)
                        .fontWeight(.medium)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(tint)
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A small capsule label: neutral, or tinted for status. Outlined under Increase Contrast.
struct StatusChip: View {
    let title: String
    let systemImage: String?
    let tint: Color?

    @Environment(\.colorSchemeContrast) private var contrast

    init(_ title: String, systemImage: String? = nil, tint: Color? = nil) {
        self.title = title
        self.systemImage = systemImage
        self.tint = tint
    }

    var body: some View {
        HStack(spacing: Look.Space.tight) {
            if let systemImage {
                Image(systemName: systemImage).foregroundStyle(tint ?? Color.secondary)
            }
            Text(title)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(tint == nil ? Color.secondary : Color.primary)
        .padding(.horizontal, Look.Space.small)
        .padding(.vertical, 3)
        .background(tint.map { AnyShapeStyle($0.opacity(0.15)) } ?? AnyShapeStyle(.quaternary), in: Capsule())
        .overlay {
            if contrast == .increased || tint != nil {
                Capsule().strokeBorder((tint ?? Color.primary).opacity(contrast == .increased ? 0.8 : 0.4),
                                       lineWidth: contrast == .increased ? 1 : 0.5)
            }
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// A one-card message with an icon, a title, optional text and trailing actions.
struct InfoCallout<Actions: View>: View {
    let title: String
    var message: String?
    let systemImage: String
    var tint: Color = .secondary
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        SectionCard {
            HStack(alignment: .center, spacing: Look.Space.medium) {
                RowIcon(.symbol(systemImage, tint), size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    if let message {
                        Text(message)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: Look.Space.medium)
                actions()
            }
            .padding(PageMetrics.rowInset)
        }
    }
}

extension InfoCallout where Actions == EmptyView {
    init(title: String, message: String? = nil, systemImage: String, tint: Color = .secondary) {
        self.init(title: title, message: message, systemImage: systemImage, tint: tint, actions: { EmptyView() })
    }
}

/// A centered empty or intro state: an orb or symbol, a bold title, a message and actions.
struct EmptyState<Actions: View>: View {
    let title: String
    let message: String
    var kind: CleanerHeroKind?
    var systemImage: String?
    var tint: Color = .secondary
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(spacing: Look.Space.large) {
            if let kind {
                HeroOrb(kind: kind, size: 120)
            } else if let systemImage {
                Image(systemName: systemImage)
                    .font(.largeTitle)
                    .imageScale(.large)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
            }
            VStack(spacing: Look.Space.small) {
                Text(title)
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
                Text(message)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 480)
            HStack(spacing: Look.Space.medium) {
                actions()
            }
            .controlSize(.large)
        }
        .padding(.vertical, 48)
        .padding(.horizontal, PageMetrics.margin)
        .frame(maxWidth: .infinity)
    }
}

extension EmptyState where Actions == EmptyView {
    init(title: String, message: String, kind: CleanerHeroKind? = nil, systemImage: String? = nil,
         tint: Color = .secondary) {
        self.init(title: title, message: message, kind: kind, systemImage: systemImage, tint: tint,
                  actions: { EmptyView() })
    }
}

/// Disclosure rows inside a card: a leading chevron, the whole row toggles, content indented.
struct CardDisclosureStyle: DisclosureGroupStyle {
    var indent: CGFloat = PageMetrics.indent

    func makeBody(configuration: Configuration) -> some View {
        CardDisclosure(configuration: configuration, indent: indent)
    }
}

private struct CardDisclosure: View {
    let configuration: DisclosureGroupStyleConfiguration
    let indent: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Look.Space.small) {
                Image(systemName: "chevron.right")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
                    .frame(width: 16, height: 16)
                    .accessibilityHidden(true)
                configuration.label
            }
            .padding(.horizontal, PageMetrics.rowInset)
            .padding(.vertical, PageMetrics.rowVertical)
            .frame(maxWidth: .infinity, minHeight: PageMetrics.richRowHeight, alignment: .leading)
            .background { RowHighlight(isHovered: hovered) }
            .contentShape(Rectangle())
            .onTapGesture(perform: toggle)
            .focusable()
            .onKeyPress(.space) { toggle(); return .handled }
            .onKeyPress(.rightArrow) {
                guard !configuration.isExpanded else { return .ignored }
                toggle()
                return .handled
            }
            .onKeyPress(.leftArrow) {
                guard configuration.isExpanded else { return .ignored }
                toggle()
                return .handled
            }
            .onHover { hovered = $0 }
            .accessibilityElement(children: .contain)
            .accessibilityAction(named: configuration.isExpanded ? "Collapse" : "Expand", toggle)
            if configuration.isExpanded {
                Divider().padding(.leading, PageMetrics.rowInset + indent)
                VStack(alignment: .leading, spacing: 0) {
                    configuration.content
                }
                .padding(.leading, indent)
                .transition(.opacity)
            }
        }
    }

    private func toggle() {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) {
            configuration.$isExpanded.wrappedValue.toggle()
        }
    }
}

extension DisclosureGroupStyle where Self == CardDisclosureStyle {
    static var card: CardDisclosureStyle { CardDisclosureStyle() }
    static func card(indent: CGFloat) -> CardDisclosureStyle { CardDisclosureStyle(indent: indent) }
}

/// Fades and lifts a page block in once. Reduce Motion: a short fade only.
private struct PageEntrance: ViewModifier {
    let index: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 10)
            .onAppear {
                guard !shown else { return }
                let animation: Animation = reduceMotion
                    ? .easeOut(duration: 0.2)
                    : .spring(duration: 0.4, bounce: 0.15).delay(0.05 * Double(min(index, 5)))
                withAnimation(animation) { shown = true }
            }
    }
}

extension View {
    /// Entrance for the hero (0) and the page's first sections (1, 2, …).
    func pageEntrance(_ index: Int) -> some View {
        modifier(PageEntrance(index: index))
    }
}

#Preview("Page layout") {
    struct Demo: Identifiable {
        let id: Int
        let name: String
        let detail: String
    }
    let demo = [
        Demo(id: 1, name: "Xcode Derived Data", detail: "~/Library/Developer/Xcode/DerivedData"),
        Demo(id: 2, name: "Browser caches", detail: "~/Library/Caches/com.apple.Safari"),
        Demo(id: 3, name: "Old downloads", detail: "~/Downloads/installer.dmg"),
    ]
    return AreaPage(kind: .cleanup) {
        AreaHeader(kind: .cleanup, value: "6.9 GB", caption: "of junk found", note: "Caches, logs and downloads.",
                   isScanning: false)
        InfoCallout(title: "Allow Full Disk Access to see more", message: "Adds the Trash and Mail downloads.",
                    systemImage: "lock.open.display", tint: .orange)
        AreaSection(title: "Caches", subtitle: "3 items · 6.9 GB", systemImage: "internaldrive",
                    tint: CleanerHeroKind.cleanup.tint, footer: "Safe to remove; apps rebuild these.") {
            CardRows(demo) { item in
                CleanerRow(title: item.name, subtitle: item.detail) {
                    RowIcon(.symbol("folder", CleanerHeroKind.cleanup.tint))
                }
            }
        }
    }
    .frame(width: 900, height: 700)
}
