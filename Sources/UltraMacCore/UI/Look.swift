import SwiftUI

/// The one set of rules every Ultra Mac surface is drawn with. A feature takes
/// its radii, spacing, selection and status colors from here rather than from
/// its own numbers, so every screen reads as one team made it. Change a value
/// here and it changes everywhere. See INTERFACE.md, "Look".
enum Look {
    /// Corner radii. Floating panels are the largest, tiles and cards the
    /// middle, and rows, keys and chips the smallest. App icons get their own.
    enum Radius {
        static let row: CGFloat = 6
        static let tile: CGFloat = 10
        static let icon: CGFloat = 13
        static let panel: CGFloat = 20
    }

    /// Spacing steps on a 4-point grid.
    enum Space {
        static let tight: CGFloat = 4
        static let small: CGFloat = 8
        static let medium: CGFloat = 12
        static let large: CGFloat = 16
    }

    /// Status colors. The same color means the same problem on every surface.
    enum Status {
        static let spelling = Color.red
        static let grammar = Color.green
        static let error = Color.red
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
                    shape.strokeBorder(Color.primary.opacity(0.75), lineWidth: 2)
                } else if highContrast {
                    shape.strokeBorder(Color.primary.opacity(0.35), lineWidth: 1)
                }
            }
            .contentShape(shape)
    }
}
