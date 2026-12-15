import Foundation
import ImageIO

/// Builds `FileFacts` for a file on disk. Reads metadata only, never the pixels.
public enum FileFactsReader {
    /// Name of the extended attribute that marks a file this app has already optimised.
    public static let optimisedMarker = "com.ultramac.optimised"

    public static func facts(for url: URL, folder: URL) -> FileFacts? {
        let values = try? url.resourceValues(forKeys: [
            .isRegularFileKey, .fileSizeKey, .ubiquitousItemDownloadingStatusKey,
        ])
        guard values?.isRegularFile == true else { return nil }
        let relative = relativePath(of: url, in: folder)
        let name = url.lastPathComponent
        let isCloud = values?.ubiquitousItemDownloadingStatus.map { $0 != .current } ?? false
        let kind = ImageKind(pathExtension: url.pathExtension)
        let placeholder = isCloud || name.hasSuffix(".icloud")
        return FileFacts(
            name: name,
            relativePath: relative,
            kind: kind,
            bytes: Int64(values?.fileSize ?? 0),
            longEdge: placeholder || kind == .other ? nil : longEdge(of: url),
            isOptimisedMarker: hasMarker(url),
            isHidden: name.hasPrefix("."),
            isCloudPlaceholder: placeholder
        )
    }

    public static func relativePath(of url: URL, in folder: URL) -> String {
        let base = folder.standardizedFileURL.path + "/"
        let full = url.standardizedFileURL.path
        return full.hasPrefix(base) ? String(full.dropFirst(base.count)) : url.lastPathComponent
    }

    /// Longest pixel edge after applying EXIF orientation. `nil` if the file is not a readable image.
    public static func longEdge(of url: URL) -> Int? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        return max(width, height)
    }

    public static func hasMarker(_ url: URL) -> Bool {
        url.path.withCString { path in
            getxattr(path, optimisedMarker, nil, 0, 0, 0) >= 0
        }
    }

    public static func setMarker(_ url: URL) {
        let value = Array("1".utf8)
        _ = url.path.withCString { path in
            value.withUnsafeBytes { buffer in
                setxattr(path, optimisedMarker, buffer.baseAddress, buffer.count, 0, 0)
            }
        }
    }
}
