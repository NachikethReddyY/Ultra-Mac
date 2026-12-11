import AppKit
import CoreGraphics
import SwiftUI

/// Tells the island a screenshot was taken: a small thumbnail and what happened to it.
@MainActor
enum ScreenshotIsland {
    static let activityID = "screenshot"

    /// "Saved" when a file was written, otherwise "Copied". A capture is always copied.
    static func label(saved: Bool) -> String { saved ? "Saved" : "Copied" }

    static func announce(_ image: CGImage, saved: Bool, center: IslandCenter = .shared) {
        guard center.isRunning else { return }
        center.post(.transient(
            id: activityID, kind: .notice, seconds: IslandBridge.noticeSeconds,
            leading: { ScreenshotThumbnail(image: image) },
            trailing: {
                Text(label(saved: saved))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
            }
        ))
    }
}

private struct ScreenshotThumbnail: View {
    let image: CGImage

    var body: some View {
        Image(decorative: image, scale: 1)
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(width: 22, height: 22)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(.white.opacity(0.35), lineWidth: 0.5))
            .accessibilityLabel("Screenshot")
    }
}
