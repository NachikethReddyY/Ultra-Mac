import SwiftUI

/// The island's outline: the top corners curve outwards into the screen edge,
/// like the notch itself, and the bottom corners are rounded. Both radii animate,
/// so the shape morphs smoothly between closed and open.
struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topRadius, bottomRadius) }
        set {
            topRadius = newValue.first
            bottomRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let top = min(topRadius, rect.width / 4, rect.height / 2)
        let bottom = min(bottomRadius, (rect.width - top * 2) / 2, rect.height - top)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        // Top-left ear: a quarter circle curving in from the screen edge.
        path.addArc(
            center: CGPoint(x: rect.minX, y: rect.minY + top), radius: top,
            startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false
        )
        path.addLine(to: CGPoint(x: rect.minX + top, y: rect.maxY - bottom))
        path.addArc(
            center: CGPoint(x: rect.minX + top + bottom, y: rect.maxY - bottom), radius: bottom,
            startAngle: .degrees(180), endAngle: .degrees(90), clockwise: true
        )
        path.addLine(to: CGPoint(x: rect.maxX - top - bottom, y: rect.maxY))
        path.addArc(
            center: CGPoint(x: rect.maxX - top - bottom, y: rect.maxY - bottom), radius: bottom,
            startAngle: .degrees(90), endAngle: .degrees(0), clockwise: true
        )
        path.addLine(to: CGPoint(x: rect.maxX - top, y: rect.minY + top))
        // Top-right ear.
        path.addArc(
            center: CGPoint(x: rect.maxX, y: rect.minY + top), radius: top,
            startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false
        )
        path.closeSubpath()
        return path
    }
}
