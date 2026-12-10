import Darwin
import Foundation
import Security

/// Security.framework, in process. No codesign/spctl processes.
public struct CodeSignatureReader: SignatureReading {
    public init() {}

    public func read(_ url: URL) -> SignatureInfo {
        let quarantined = getxattr(url.path, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW) >= 0
        var created: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &created) == errSecSuccess, let code = created else {
            return SignatureInfo(status: .unreadable, isNotarized: nil, isQuarantined: quarantined)
        }
        let notarized = Self.passes(code, "notarized")
        let validity = SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSDoNotValidateResources), nil)
        if validity == errSecCSUnsigned {
            return SignatureInfo(status: .unsigned, isNotarized: notarized, isQuarantined: quarantined)
        }
        if validity != errSecSuccess {
            return SignatureInfo(status: .invalid, isNotarized: notarized, isQuarantined: quarantined)
        }
        let status: SignatureStatus
        if Self.passes(code, "anchor apple") == true {
            status = .apple
        } else if Self.passes(code, "anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.9] exists") == true {
            status = .appStore
        } else {
            status = Self.signingStatus(code)
        }
        return SignatureInfo(status: status, isNotarized: notarized, isQuarantined: quarantined)
    }

    /// nil when the requirement text cannot be compiled.
    private static func passes(_ code: SecStaticCode, _ requirement: String) -> Bool? {
        var created: SecRequirement?
        guard SecRequirementCreateWithString(requirement as CFString, [], &created) == errSecSuccess, let req = created else {
            return nil
        }
        return SecStaticCodeCheckValidity(code, [], req) == errSecSuccess
    }

    private static func signingStatus(_ code: SecStaticCode) -> SignatureStatus {
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any]
        else { return .adHoc }
        let flags = (dict[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        if flags & SecCodeSignatureFlags.adhoc.rawValue != 0 { return .adHoc }
        if let team = dict[kSecCodeInfoTeamIdentifier as String] as? String, !team.isEmpty {
            return .developerID(team: team)
        }
        return .adHoc
    }
}
