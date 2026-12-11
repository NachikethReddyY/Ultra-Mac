import Foundation

/// Splits a volume's capacity into what a scan counted, what it did not see, purgeable space and free space.
public struct DiskBreakdown: Hashable, Sendable {
    public enum Kind: String, CaseIterable, Sendable { case scanned, hidden, purgeable, free }

    public struct Segment: Hashable, Sendable {
        public let kind: Kind
        public let bytes: Int64

        public init(kind: Kind, bytes: Int64) {
            self.kind = kind
            self.bytes = bytes
        }
    }

    public let total: Int64
    public let segments: [Segment]   // in Kind order, zero-byte segments kept; bytes sum == total (clamped)

    public init(total: Int64, segments: [Segment]) {
        self.total = total
        self.segments = segments
    }

    /// scanned = min(scanned, used); hidden = used - scanned; purgeable = volume.purgeable;
    /// free = volume.available. If the sum exceeds total, free is reduced to fit.
    public static func make(volume: VolumeSpace, scannedBytes: Int64) -> DiskBreakdown {
        let total = max(0, volume.total)
        let used = min(max(0, volume.used), total)
        let scanned = min(max(0, scannedBytes), used)
        let hidden = used - scanned
        let purgeable = min(max(0, volume.purgeable), total - used)
        let free = min(max(0, volume.available), total - used - purgeable)
        let bytes: [Kind: Int64] = [.scanned: scanned, .hidden: hidden, .purgeable: purgeable, .free: free]
        return DiskBreakdown(total: total, segments: Kind.allCases.map { Segment(kind: $0, bytes: bytes[$0] ?? 0) })
    }
}
