import AppKit
import SwiftUI

/// Tints for each Cleaner area. Every value is a system color, so Dark Mode and
/// Increase Contrast follow without any code of our own.
extension CleanerHeroKind {
    var tint: Color {
        switch self {
        case .checkup: Color.accentColor
        case .cleanup: Color.green
        case .protection: Color.blue
        case .performance: Color.orange
        case .applications: Color.indigo
        case .clutter: Color.teal
        case .disk: Color.purple
        }
    }
}

extension CleanerArea {
    var tint: Color { CleanerHeroKind(self).tint }
}

/// Sizes shared by the Cleaner screens. Only these numbers, not ad hoc values.
enum CleanerStyle {
    static let cardHeight: CGFloat = 180
    static let headerOrb: CGFloat = 72
    static let cardOrb: CGFloat = 64
    static let heroOrb: CGFloat = 168
}

/// Colors for the disk map. Top-level folders take the next hue; deeper rings
/// are the same hue mixed toward white (Light) or black (Dark).
enum DiskPalette {
    static let colors: [Color] = [
        .blue, .purple, .pink, .orange, .yellow, .green,
        .teal, .indigo, .cyan, .mint, .red, .brown,
    ]

    static func color(_ index: Int, depth: Int, scheme: ColorScheme) -> Color {
        let count = colors.count
        let base = colors[((index % count) + count) % count]
        let amount = 0.18 * Double(max(0, depth - 1))
        guard amount > 0 else { return base }
        return base.mix(with: scheme == .dark ? .black : .white, by: amount)
    }
}

/// Opens links and reveals files for Cleaner screens, the one place that calls NSWorkspace.
enum CleanerLinks {
    @MainActor
    static func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    @MainActor
    static func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
