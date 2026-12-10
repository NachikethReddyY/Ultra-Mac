import Foundation
import SystemConfiguration

/// System proxy settings, read in process with SCDynamicStoreCopyProxies.
public struct ProxySettings: Hashable, Sendable {
    public var httpProxy: String?    // "host:port"
    public var httpsProxy: String?
    public var socksProxy: String?
    public var autoConfigURL: String?

    public init(httpProxy: String? = nil, httpsProxy: String? = nil, socksProxy: String? = nil, autoConfigURL: String? = nil) {
        self.httpProxy = httpProxy
        self.httpsProxy = httpsProxy
        self.socksProxy = socksProxy
        self.autoConfigURL = autoConfigURL
    }

    public static func current() -> ProxySettings {
        guard let dict = SCDynamicStoreCopyProxies(nil) as? [String: Any] else { return ProxySettings() }
        func endpoint(_ enabled: String, _ host: String, _ port: String) -> String? {
            guard (dict[enabled] as? NSNumber)?.intValue == 1, let name = dict[host] as? String, !name.isEmpty else {
                return nil
            }
            guard let number = (dict[port] as? NSNumber)?.intValue else { return name }
            return "\(name):\(number)"
        }
        let autoConfig = (dict["ProxyAutoConfigEnable"] as? NSNumber)?.intValue == 1
            ? dict["ProxyAutoConfigURLString"] as? String : nil
        return ProxySettings(
            httpProxy: endpoint("HTTPEnable", "HTTPProxy", "HTTPPort"),
            httpsProxy: endpoint("HTTPSEnable", "HTTPSProxy", "HTTPSPort"),
            socksProxy: endpoint("SOCKSEnable", "SOCKSProxy", "SOCKSPort"),
            autoConfigURL: autoConfig)
    }

    /// nil when no proxy is set.
    public var finding: ProtectionFinding? {
        let values = [httpProxy, httpsProxy, socksProxy, autoConfigURL].compactMap { $0 }
        guard let first = values.first else { return nil }
        return ProtectionFinding(
            id: "networkProxy:\(first)", kind: .networkProxy, level: .worthALook,
            title: "Web traffic goes through a proxy", subtitle: first,
            reasons: ["If you or your work didn’t set this up, it’s worth a look."],
            revealURL: nil, removableURL: nil, appBundleID: nil)
    }
}

/// Version and date of Apple's built-in XProtect malware definitions bundle. Read-only.
public struct XProtectStatus: Hashable, Sendable {
    public static let defaultBundleURL = URL(fileURLWithPath: "/Library/Apple/System/Library/CoreServices/XProtect.bundle")

    public let version: String
    public let updated: Date?

    public static func read(bundle: URL = defaultBundleURL) -> XProtectStatus? {
        let infoURL = bundle.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: infoURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let version = (plist["CFBundleShortVersionString"] as? String) ?? (plist["CFBundleVersion"] as? String)
        else { return nil }
        let attributes = try? FileManager.default.attributesOfItem(atPath: bundle.path)
        return XProtectStatus(version: version, updated: attributes?[.modificationDate] as? Date)
    }
}
