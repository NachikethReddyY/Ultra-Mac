import Foundation

/// Capacity of the volume that holds a folder, read from the volume's resource values.
public struct VolumeSpace: Hashable, Sendable {
    public let total: Int64
    public let available: Int64
    public let availableForImportantUsage: Int64

    public init(total: Int64, available: Int64, availableForImportantUsage: Int64) {
        self.total = total
        self.available = available
        self.availableForImportantUsage = availableForImportantUsage
    }

    public var used: Int64 { total - available }

    /// Space macOS can free by itself (mostly local snapshots and caches).
    public var purgeable: Int64 { max(0, availableForImportantUsage - available) }

    /// Used space the scan of a folder did not see.
    public func elsewhere(scanned: Int64) -> Int64 { max(0, used - scanned) }

    public static func read(for url: URL) -> VolumeSpace? {
        let keys: Set<URLResourceKey> = [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
        ]
        guard let values = try? url.resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity,
              let available = values.volumeAvailableCapacity
        else { return nil }
        let important = values.volumeAvailableCapacityForImportantUsage ?? Int64(available)
        return VolumeSpace(total: Int64(total), available: Int64(available), availableForImportantUsage: important)
    }
}
