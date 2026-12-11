import Foundation

/// Pure rules over launchd items. Nothing here loads, unloads or edits a job.
public enum PersistenceInspector {
    public static func findings(
        items: [StartupItem], home: URL,
        exists: (String) -> Bool,
        arguments: (URL) -> [String],
        signature: (URL) -> SignatureInfo
    ) -> [ProtectionFinding] {
        items.compactMap { item in
            guard let program = item.program, program.hasPrefix("/") else { return nil }
            if item.label.hasPrefix("com.apple."), program.hasPrefix("/System/") || program.hasPrefix("/usr/") {
                return nil
            }
            var reasons: [String] = []
            var level = FindingLevel.worthALook
            let programExists = exists(program)
            let runner = ProtectionRules.scriptRunners.contains(URL(fileURLWithPath: program).lastPathComponent)

            if !programExists {
                reasons.append("Its program is missing, so it is probably left over from a removed app.")
            }
            let hidden = program.split(separator: "/").contains { $0.hasPrefix(".") }
            if hidden || ProtectionRules.unusualPrefixes.contains(where: program.hasPrefix) {
                reasons.append("It runs a program from a hidden or temporary folder.")
            }
            if programExists, !runner, isUnsigned(signature(URL(fileURLWithPath: program)).status) {
                reasons.append("Its program is not signed by an identified developer.")
            }
            if runner, arguments(item.url).contains(where: isRiskyArgument) {
                reasons.append("It runs a script or downloads something each time you log in.")
            }
            if let match = ProtectionRules.adwareMatch(item.label + " " + program) {
                level = .likelyAdware
                reasons.append(ProtectionRules.adwareReason(match))
            }
            guard !reasons.isEmpty else { return nil }
            return ProtectionFinding(
                id: "loginProgram:\(item.url.path)", kind: .loginProgram, level: level,
                title: item.label, subtitle: CleanerPath.display(item.url), reasons: reasons,
                revealURL: item.url, removableURL: item.scope == .userAgent ? item.url : nil, appBundleID: nil)
        }
    }

    /// ProgramArguments of a plist, or [] when it has none or cannot be read.
    public static func arguments(ofPlistAt url: URL) -> [String] {
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        else { return [] }
        return plist["ProgramArguments"] as? [String] ?? []
    }

    static func isUnsigned(_ status: SignatureStatus) -> Bool {
        switch status {
        case .unsigned, .adHoc, .invalid: true
        default: false
        }
    }

    private static func isRiskyArgument(_ argument: String) -> Bool {
        ["http://", "https://", "/."].contains(where: argument.contains)
            || ProtectionRules.unusualPrefixes.contains(where: argument.contains)
    }
}
