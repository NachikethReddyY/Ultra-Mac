import Foundation

public struct BrowserProfile: Hashable, Sendable {
    public let browser: String
    public let profile: String
    public let extensionsURL: URL
}

/// Chromium browser extensions and forced-install policies. Reads manifests only; nothing is changed.
public enum BrowserExtensionInspector {
    private static let roots: [(browser: String, path: String)] = [
        ("Chrome", "Library/Application Support/Google/Chrome"),
        ("Brave", "Library/Application Support/BraveSoftware/Brave-Browser"),
        ("Edge", "Library/Application Support/Microsoft Edge"),
        ("Vivaldi", "Library/Application Support/Vivaldi"),
        ("Arc", "Library/Application Support/Arc/User Data"),
    ]
    private static let broadPatterns: Set<String> = ["<all_urls>", "*://*/*", "http://*/*", "https://*/*"]
    private static let policyNames = ["com.google.Chrome.plist", "com.brave.Browser.plist", "com.microsoft.Edge.plist"]

    public static func profiles(home: URL) -> [BrowserProfile] {
        roots.flatMap { root in
            subfolders(of: home.appendingPathComponent(root.path, isDirectory: true))
                .filter { $0.lastPathComponent == "Default" || $0.lastPathComponent.hasPrefix("Profile ") }
                .map { folder in
                    BrowserProfile(browser: root.browser, profile: folder.lastPathComponent,
                                   extensionsURL: folder.appendingPathComponent("Extensions", isDirectory: true))
                }
        }
    }

    public static func findings(in profiles: [BrowserProfile]) -> [ProtectionFinding] {
        profiles.flatMap { profile in
            subfolders(of: profile.extensionsURL).compactMap { finding(forIDFolder: $0, profile: profile) }
        }
    }

    /// ExtensionInstallForcelist in the given managed or user preference plists.
    public static func policyFindings(plists: [URL]) -> [ProtectionFinding] {
        plists.compactMap { url in
            guard let data = try? Data(contentsOf: url),
                  let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                  let forced = plist["ExtensionInstallForcelist"] as? [Any], !forced.isEmpty
            else { return nil }
            return ProtectionFinding(
                id: "browserPolicy:\(url.path)", kind: .browserPolicy, level: .worthALook,
                title: "An extension is forced on by a policy", subtitle: CleanerPath.display(url),
                reasons: ["If your Mac isn’t managed by work or school, this is worth a look."],
                revealURL: url, removableURL: nil, appBundleID: nil)
        }
    }

    public static func standardPolicyPlists(home: URL) -> [URL] {
        let managed = URL(fileURLWithPath: "/Library/Managed Preferences", isDirectory: true)
        let user = home.appendingPathComponent("Library/Preferences", isDirectory: true)
        return policyNames.map { managed.appendingPathComponent($0) } + policyNames.map { user.appendingPathComponent($0) }
    }

    // MARK: - One extension

    private static func finding(forIDFolder idFolder: URL, profile: BrowserProfile) -> ProtectionFinding? {
        let id = idFolder.lastPathComponent
        let versions = subfolders(of: idFolder).sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
        guard let versionFolder = versions.last,
              let manifest = manifest(in: versionFolder)
        else { return nil }

        let name = displayName(manifest, id: id, folder: versionFolder)
        var reasons: [String] = []
        var level = FindingLevel.worthALook

        let updateHost = (manifest["update_url"] as? String).flatMap { URL(string: $0)?.host?.lowercased() }
        if updateHost.map({ !ProtectionRules.storeUpdateHosts.contains($0) }) ?? true {
            reasons.append("It was not installed from the browser’s store.")
        }
        let grants = strings(manifest["permissions"]) + strings(manifest["host_permissions"])
        if grants.contains(where: broadPatterns.contains), let risky = riskyLabel(in: grants) {
            reasons.append("It can read every website and change \(risky) settings.")
        }
        if let match = ProtectionRules.adwareMatch(name + " " + id) {
            level = .likelyAdware
            reasons.append(ProtectionRules.adwareReason(match))
        }
        guard !reasons.isEmpty else { return nil }
        return ProtectionFinding(
            id: "browserExtension:\(profile.browser):\(profile.profile):\(id)", kind: .browserExtension, level: level,
            title: name, subtitle: "\(profile.browser) · \(profile.profile)", reasons: reasons,
            revealURL: idFolder, removableURL: nil, appBundleID: nil)
    }

    /// The first risky permission present, worded for the reason line.
    private static func riskyLabel(in grants: [String]) -> String? {
        ["proxy", "management", "debugger"].first { grants.contains($0) }.map { $0 == "management" ? "extension" : $0 }
    }

    private static func manifest(in folder: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("manifest.json")),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return object
    }

    /// `name`, with `__MSG_key__` resolved from the default locale. Falls back to the extension id.
    private static func displayName(_ manifest: [String: Any], id: String, folder: URL) -> String {
        let raw = manifest["name"] as? String ?? ""
        guard raw.hasPrefix("__MSG_"), raw.hasSuffix("__") else { return raw.isEmpty ? id : raw }
        let key = String(raw.dropFirst(6).dropLast(2))
        let locale = (manifest["default_locale"] as? String) ?? "en"
        let messages = folder.appendingPathComponent("_locales/\(locale)/messages.json")
        guard let data = try? Data(contentsOf: messages),
              let table = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entry = table.first(where: { $0.key.lowercased() == key.lowercased() })?.value as? [String: Any],
              let message = entry["message"] as? String, !message.isEmpty
        else { return id }
        return message
    }

    private static func strings(_ value: Any?) -> [String] {
        (value as? [Any] ?? []).compactMap { $0 as? String }
    }

    private static func subfolders(of url: URL) -> [URL] {
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return entries.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
    }
}

/// Apps whose signature is unusual. Apple and App Store apps are skipped.
public enum AppSignatureInspector {
    public static func findings(apps: [InstalledApp], signature: (URL) -> SignatureInfo) -> [ProtectionFinding] {
        apps.compactMap { app in
            guard !app.isAppleApp, !app.isAppStoreApp,
                  !app.bundleID.hasPrefix("com.funmac.app") else { return nil }
            let info = signature(app.url)
            var reasons: [String] = []
            var level = FindingLevel.worthALook
            switch info.status {
            case .unsigned, .adHoc:
                reasons.append("It is not signed by an identified developer.")
            case .invalid:
                reasons.append("Its signature is broken, so it may have been changed after it was signed.")
            case .developerID where info.isNotarized == false && info.isQuarantined:
                reasons.append("Apple has not checked it for malicious software (not notarized).")
            default:
                break
            }
            if let match = ProtectionRules.adwareMatch(app.name + " " + app.bundleID) {
                level = .likelyAdware
                reasons.append(ProtectionRules.adwareReason(match))
            }
            guard !reasons.isEmpty else { return nil }
            return ProtectionFinding(
                id: "app:\(app.url.path)", kind: .app, level: level, title: app.name,
                subtitle: CleanerPath.display(app.url), reasons: reasons,
                revealURL: app.url, removableURL: nil, appBundleID: app.bundleID)
        }
    }
}
