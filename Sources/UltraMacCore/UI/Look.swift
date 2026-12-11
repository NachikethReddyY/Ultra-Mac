import SwiftUI

/// The one set of rules every Ultra Mac surface is drawn with. A feature takes
/// its radii, spacing, selection and status colors from here rather than from
/// its own numbers, so every screen reads as one team made it. Change a value
/// here and it changes everywhere. See INTERFACE.md, "Look".
///
/// The window follows System Settings: a pane header, then grouped sections of
/// standard controls on the plain window background. Color carries meaning
/// (an icon, a status), never decoration, and motion only shows a change.
enum Look {
    /// Corner radii. Floating panels are the largest, tiles and cards the
    /// middle, and rows, keys and chips the smallest. Icons scale with their size.
    enum Radius {
        static let row: CGFloat = 6
        static let tile: CGFloat = 10
        static let panel: CGFloat = 20

        /// An icon tile's corner radius: about 22% of its side, the proportion
        /// of a Mac app icon, so icons of every size share one shape.
        static func icon(for side: CGFloat) -> CGFloat { (side * 0.225).rounded() }
    }

    /// Spacing steps on a 4-point grid.
    enum Space {
        static let tight: CGFloat = 4
        static let small: CGFloat = 8
        static let medium: CGFloat = 12
        static let large: CGFloat = 16
        static let xLarge: CGFloat = 20
        static let section: CGFloat = 24
    }

    /// Icon tile sizes: in a list row, at the top of a page, and in an empty state.
    enum Icon {
        static let row: CGFloat = 24
        static let cell: CGFloat = 40
        static let header: CGFloat = 48
        static let empty: CGFloat = 64
    }

    /// The widest a column of grouped content grows before it is centered,
    /// so lines stay readable in a wide window.
    static let readableWidth: CGFloat = 760

    /// Status colors. The same color means the same problem on every surface.
    enum Status {
        static let spelling = Color.red
        static let grammar = Color.green
        static let error = Color.red
        static let ready = Color.green
        static let attention = Color.orange
    }
}

extension View {
    /// Selection for tiles and cards (emoji, suggestions, tones): a quiet fill,
    /// or an accent tint with an outline when chosen. `highContrast` adds an
    /// outline to every tile, for Increase Contrast.
    func lookTile(selected: Bool, highContrast: Bool = false, radius: CGFloat = Look.Radius.tile) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return self
            .background {
                shape.fill(selected ? AnyShapeStyle(Color.accentColor.opacity(0.22)) : AnyShapeStyle(.quinary))
            }
            .overlay {
                if selected {
                    shape.strokeBorder(Color.accentColor, lineWidth: 2)
                } else if highContrast {
                    shape.strokeBorder(Color.primary.opacity(0.35), lineWidth: 1)
                }
            }
            .contentShape(shape)
    }
}
