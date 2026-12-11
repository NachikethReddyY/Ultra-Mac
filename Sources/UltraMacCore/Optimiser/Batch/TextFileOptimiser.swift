import Foundation

/// Minifies JSON and SVG files. Each result is checked by re-parsing before it is kept.
public struct TextFileOptimiser: FileOptimiser {
    public let id = "batch-text"
    public let categories: Set<FileCategory> = [.json, .svg]
    public var isAvailable: Bool { true }

    private static let maxBytes: Int64 = 50 * 1024 * 1024

    public init() {}

    public func optimise(input: URL, output: URL, options: BatchOptions) async throws {
        let size = (try FileManager.default.attributesOfItem(atPath: input.path)[.size] as? NSNumber)?.int64Value ?? 0
        if size > Self.maxBytes { throw BatchSkip(.tooLarge) }

        let data = try Data(contentsOf: input)
        let minified: Data?
        switch FileCategory(pathExtension: input.pathExtension) {
        case .json: minified = Self.minifyJSON(data)
        case .svg: minified = Self.minifySVG(data)
        default: minified = nil
        }
        guard let minified else { throw BatchSkip(.unsupported) }
        // Same size is written too; the replacer rejects it as not smaller.
        try minified.write(to: output)
    }

    /// Removes whitespace outside strings. Returns nil for invalid JSON.
    public static func minifyJSON(_ data: Data) -> Data? {
        var output = Data()
        output.reserveCapacity(data.count)
        var inString = false
        var escaped = false
        for byte in data {
            if inString {
                output.append(byte)
                if escaped {
                    escaped = false
                } else if byte == 0x5C {
                    escaped = true
                } else if byte == 0x22 {
                    inString = false
                }
            } else if byte == 0x22 {
                inString = true
                output.append(byte)
            } else if byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D {
                continue
            } else {
                output.append(byte)
            }
        }
        guard let original = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
              let minified = try? JSONSerialization.jsonObject(with: output, options: [.fragmentsAllowed]),
              (original as AnyObject).isEqual(minified as AnyObject)
        else { return nil }
        return output
    }

    /// Conservative SVG minify (rules below). Returns nil when the result does not parse.
    public static func minifySVG(_ data: Data) -> Data? {
        guard let source = String(data: data, encoding: .utf8), let sourceCount = elementCount(data) else { return nil }
        var text = source
        // Comments are removed only when no CDATA section could hide a `<!--`.
        if !text.contains("<![CDATA[") {
            text = text.replacingOccurrences(of: "<!--[\\s\\S]*?-->", with: "", options: .regularExpression)
        }
        // Whitespace between tags is only dropped when no element's text content depends on it.
        let preserving = ["<text", "<tspan", "<textPath", "<style", "<script", "<foreignObject", "xml:space"]
        if !preserving.contains(where: { text.contains($0) }) {
            text = text.replacingOccurrences(of: "(?<=>)\\s+(?=<)", with: "", options: .regularExpression)
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)

        let minified = Data(text.utf8)
        guard elementCount(minified) == sourceCount else { return nil }
        return minified
    }

    /// Number of start tags, or nil when the data does not parse as XML.
    private static func elementCount(_ data: Data) -> Int? {
        let counter = ElementCounter()
        let parser = XMLParser(data: data)
        parser.delegate = counter
        guard parser.parse() else { return nil }
        return counter.count
    }
}

private final class ElementCounter: NSObject, XMLParserDelegate {
    var count = 0

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        count += 1
    }
}
