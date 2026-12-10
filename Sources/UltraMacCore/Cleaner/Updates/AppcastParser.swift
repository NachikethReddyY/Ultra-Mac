import Foundation

public struct AppcastItem: Hashable, Sendable {
    public var title: String?
    public var version: String?             // sparkle:version (element or enclosure attribute)
    public var shortVersion: String?        // sparkle:shortVersionString
    public var minimumSystemVersion: String?
    public var channel: String?
}

public enum AppcastParser {
    public static func items(from data: Data) -> [AppcastItem] {
        let reader = AppcastReader()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.delegate = reader
        parser.parse()
        return reader.items
    }

    /// Highest `version ?? shortVersion` among items with no channel whose minimum system is <= `os`.
    public static func latest(_ items: [AppcastItem], os: OperatingSystemVersion) -> AppcastItem? {
        let current = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        var best: (item: AppcastItem, version: String)?
        for item in items where item.channel == nil {
            guard let version = item.version ?? item.shortVersion else { continue }
            if let minimum = item.minimumSystemVersion,
               VersionCompare.compare(minimum, current) == .orderedDescending { continue }
            if let top = best, VersionCompare.compare(version, top.version) != .orderedDescending { continue }
            best = (item, version)
        }
        return best?.item
    }
}

private final class AppcastReader: NSObject, XMLParserDelegate {
    private(set) var items: [AppcastItem] = []
    private var current: AppcastItem?
    private var text = ""

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String]) {
        text = ""
        if elementName == "item" {
            current = AppcastItem()
        } else if elementName == "enclosure", var item = current {
            item.version = item.version ?? attributeDict["sparkle:version"]
            item.shortVersion = item.shortVersion ?? attributeDict["sparkle:shortVersionString"]
            current = item
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = trimmed.isEmpty ? nil : trimmed
        switch elementName {
        case "item":
            if let current { items.append(current) }
            current = nil
        case "title": current?.title = value
        case "sparkle:version": current?.version = value
        case "sparkle:shortVersionString": current?.shortVersion = value
        case "sparkle:minimumSystemVersion": current?.minimumSystemVersion = value
        case "sparkle:channel": current?.channel = value
        default: break
        }
    }
}
