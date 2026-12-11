import SwiftUI

/// The Cleaner's area icon: the area's symbol on a flat, rounded tile in its
/// color, the same shape as every other feature icon in the app (see
/// `FeatureIcon`). While `isActive`, the symbol pulses gently; with Reduce
/// Motion it stays still.
struct HeroOrb: View {
    let kind: CleanerHeroKind
    let size: CGFloat
    var isActive = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        FeatureIcon(symbol: kind.symbol, tint: kind.tint, side: size)
            .symbolEffect(.pulse, options: .repeating, isActive: isActive && !reduceMotion)
            .accessibilityHidden(true)
    }
}

#Preview("Area icons") {
    HStack(spacing: 20) {
        ForEach(CleanerHeroKind.allCases, id: \.self) { kind in
            HeroOrb(kind: kind, size: 48)
        }
    }
    .padding(40)
}
