import SwiftUI

/// Progress for a scan, drawn with the system's own control: a determinate
/// circle when `progress` is set, the standard spinner otherwise. Sized by the
/// control size, so it reads like progress anywhere else on the Mac.
struct ScanRing: View {
    let progress: Double?
    let tint: Color
    var lineWidth: CGFloat = 6

    var body: some View {
        Group {
            if let progress {
                ProgressView(value: min(max(progress, 0), 1))
                    .progressViewStyle(.circular)
            } else {
                ProgressView()
                    .progressViewStyle(.circular)
            }
        }
        .controlSize(.small)
        .accessibilityLabel("Scanning")
    }
}

/// The page background. It used to be a tinted wash; window content now sits
/// on the plain window background, as in System Settings, so color is kept
/// for meaning (icons, status) rather than decoration.
struct AreaBackdrop: View {
    let tint: Color
    var isAnimated = false

    var body: some View {
        Color(nsColor: .windowBackgroundColor)
            .accessibilityHidden(true)
    }
}
