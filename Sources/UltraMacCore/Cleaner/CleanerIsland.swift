import SwiftUI

/// Tells the island how much space a clean freed.
@MainActor
enum CleanerIsland {
    static let activityID = "cleaner"

    /// "Freed 2.3 GB", or nil when nothing was freed.
    static func text(freedBytes: Int64) -> String? {
        guard freedBytes > 0 else { return nil }
        return "Freed \(IslandBridge.bytes(freedBytes))"
    }

    static func announce(_ report: DeletionReport, center: IslandCenter = .shared) {
        guard center.isRunning, !report.dryRun, let text = text(freedBytes: report.bytesFreed) else { return }
        center.post(.transient(
            id: activityID, kind: .notice, seconds: IslandBridge.noticeSeconds,
            leading: { Image(systemName: "bubbles.and.sparkles").font(.system(size: 14)).foregroundStyle(.cyan) },
            trailing: {
                Text(text)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1)
            }
        ))
    }
}
