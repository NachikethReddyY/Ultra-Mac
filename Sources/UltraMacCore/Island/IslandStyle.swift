import SwiftUI

// The island's page kit. Every tab is built from these so the pages read as
// one surface: a header row either side of the camera, a body below, rounded
// type, tinted capsules and glass circles. See TimerDeckView for the model page.

private struct IslandNotchSizeKey: EnvironmentKey {
    static let defaultValue = CGSize(width: 185, height: 34)
}

extension EnvironmentValues {
    /// The camera housing's size, so pages can keep their header clear of it.
    public var islandNotchSize: CGSize {
        get { self[IslandNotchSizeKey.self] }
        set { self[IslandNotchSizeKey.self] = newValue }
    }
}

/// Type and colour for island pages.
public enum IslandStyle {
    /// Page and section titles, chips.
    public static let title = Font.system(size: 13, weight: .bold, design: .rounded)
    /// Body text: track names, event titles, file names.
    public static let body = Font.system(size: 13, weight: .semibold, design: .rounded)
    /// Secondary lines under body text.
    public static let caption = Font.system(size: 11, weight: .medium, design: .rounded)
    /// The one large figure a page may have: a countdown, a date.
    public static let figure = Font.system(size: 40, weight: .bold, design: .rounded)

    public static let secondary = Color.white.opacity(0.6)
    public static let fill = Color.white.opacity(0.14)

    public static let orange = Color(red: 1.0, green: 0.62, blue: 0.18)
    public static let green = Color(red: 0.35, green: 0.85, blue: 0.62)
    public static let pink = Color(red: 1.0, green: 0.36, blue: 0.52)
    public static let blue = Color(red: 0.38, green: 0.66, blue: 1.0)
    public static let purple = Color(red: 0.70, green: 0.52, blue: 1.0)
    /// Page colours for the navigation pill and Apps grid: each page its own.
    public static let indigo = Color(red: 0.45, green: 0.50, blue: 1.0)
    public static let red = Color(red: 0.95, green: 0.35, blue: 0.35)
    public static let teal = Color(red: 0.20, green: 0.75, blue: 0.70)

    /// Circle buttons and the primary capsule are this tall.
    public static let controlHeight: CGFloat = 40
}

/// A page: `leading` and `trailing` sit either side of the camera in the
/// notch-high header row, `content` fills the rest.
public struct IslandPage<Leading: View, Trailing: View, Content: View>: View {
    @Environment(\.islandNotchSize) private var notch
    private let leading: Leading
    private let trailing: Trailing
    private let content: Content

    public init(
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder content: () -> Content
    ) {
        self.leading = leading()
        self.trailing = trailing()
        self.content = content()
    }

    public var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 0) {
                leading.frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: notch.width + 16)
                trailing.frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(height: notch.height)
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .foregroundStyle(.white)
    }
}

/// Segmented choices as separate capsules, the chosen one tinted.
public struct IslandChips<Item: Hashable>: View {
    let items: [Item]
    @Binding var selection: Item
    let title: (Item) -> String
    let tint: (Item) -> Color

    public init(_ items: [Item], selection: Binding<Item>, title: @escaping (Item) -> String, tint: @escaping (Item) -> Color) {
        self.items = items
        self._selection = selection
        self.title = title
        self.tint = tint
    }

    public var body: some View {
        HStack(spacing: 6) {
            ForEach(items, id: \.self) { item in
                let selected = item == selection
                Button {
                    withAnimation(.snappy(duration: 0.3)) { selection = item }
                } label: {
                    Text(title(item))
                        .font(IslandStyle.title)
                        .foregroundStyle(selected ? tint(item) : .white.opacity(0.75))
                        .padding(.horizontal, 12)
                        .frame(height: 26)
                        .background(Capsule().fill(selected ? tint(item).opacity(0.28) : IslandStyle.fill))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

/// The page's main action: a wide tinted capsule.
public struct IslandCapsuleButton: View {
    let title: String
    let tint: Color
    var width: CGFloat = 128
    let action: () -> Void

    public init(_ title: String, tint: Color, width: CGFloat = 128, action: @escaping () -> Void) {
        self.title = title
        self.tint = tint
        self.width = width
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundStyle(tint)
                .frame(width: width, height: IslandStyle.controlHeight)
                .background(Capsule().fill(tint.opacity(0.26)))
                .contentShape(Capsule())
                .contentTransition(.interpolate)
        }
        .buttonStyle(.plain)
    }
}

/// A round glass button with a symbol. `size` shrinks it for header rows.
public struct IslandCircleButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = IslandStyle.controlHeight
    var tint: Color? = nil
    var badge: Int? = nil
    let action: () -> Void

    public init(_ symbol: String, label: String, size: CGFloat = IslandStyle.controlHeight, tint: Color? = nil, badge: Int? = nil, action: @escaping () -> Void) {
        self.symbol = symbol
        self.label = label
        self.size = size
        self.tint = tint
        self.badge = badge
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundStyle(tint ?? .white.opacity(0.88))
                .frame(width: size, height: size)
                .background(Circle().fill(tint.map { $0.opacity(0.24) } ?? IslandStyle.fill))
                .overlay(alignment: .topTrailing) {
                    if let badge {
                        Text("\(badge)")
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .foregroundStyle(.black)
                            .padding(3)
                            .background(Circle().fill(tint ?? IslandStyle.orange))
                            .offset(x: 2, y: -2)
                    }
                }
                .contentShape(Circle())
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// A quiet message for a page with nothing to show yet.
public struct IslandEmptyState: View {
    let symbol: String
    let title: String
    var detail: String? = nil

    public init(symbol: String, title: String, detail: String? = nil) {
        self.symbol = symbol
        self.title = title
        self.detail = detail
    }

    public var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 22, weight: .semibold))
            Text(title).font(IslandStyle.body)
            if let detail { Text(detail).font(IslandStyle.caption).foregroundStyle(IslandStyle.secondary) }
        }
        .foregroundStyle(.white.opacity(0.7))
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
