import Darwin
import Foundation

/// APFS clone facts about one file, read with `getattrlist`. Any failure (not APFS,
/// unsupported attribute, missing file) yields nil.
public struct CloneInfo: Hashable, Sendable {
    public let cloneID: UInt64
    /// True when APFS says the file may share blocks with a clone.
    public let mayShareBlocks: Bool
    /// Bytes only this file owns (not shared with clones).
    public let privateSize: Int64

    private static let bitMapCount: UInt16 = 5
    private static let fsoptNoFollow: UInt32 = 0x1
    private static let fsoptAttrCmnExtended: UInt32 = 0x20
    private static let cmnextPrivateSize: UInt32 = 0x8
    private static let cmnextCloneID: UInt32 = 0x100
    private static let cmnextExtFlags: UInt32 = 0x200
    private static let efMayShareBlocks: UInt64 = 0x1

    public static func read(_ url: URL) -> CloneInfo? {
        var request = attrlist()
        request.bitmapcount = bitMapCount
        request.forkattr = cmnextPrivateSize | cmnextCloneID | cmnextExtFlags
        var buffer = [UInt8](repeating: 0, count: 64)
        let size = buffer.count
        let options = fsoptNoFollow | fsoptAttrCmnExtended
        let status = url.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return getattrlist(path, &request, &buffer, size, options)
        }
        guard status == 0 else { return nil }
        return buffer.withUnsafeBytes { raw -> CloneInfo? in
            // Layout: UInt32 total length, off_t private size, UInt64 clone id, UInt64 ext flags.
            guard raw.count >= 28, raw.loadUnaligned(as: UInt32.self) >= 28 else { return nil }
            let privateSize = raw.loadUnaligned(fromByteOffset: 4, as: Int64.self)
            let cloneID = raw.loadUnaligned(fromByteOffset: 12, as: UInt64.self)
            let flags = raw.loadUnaligned(fromByteOffset: 20, as: UInt64.self)
            return CloneInfo(cloneID: cloneID, mayShareBlocks: flags & efMayShareBlocks != 0, privateSize: privateSize)
        }
    }
}
