import Foundation
import Observation

/// Runs every protection check off the main actor and publishes read-only findings.
/// A read-only look: it lists login programs, extensions, apps and proxies that are worth a look.
@MainActor @Observable
public final class ProtectionStore {
    public private(set) var phase: CleanerService.Phase = .idle
    /// Sorted: level descending, then `FindingKind` order, then title.
    public private(set) var findings: [ProtectionFinding] = []
    public private(set) var xprotect: XProtectStatus?

    private let home: URL
    private let signatures: any SignatureReading
    private let startupRoots: [(URL, StartupScope)]
    private let policyPlists: [URL]
    private let proxies: @Sendable () -> ProxySettings
    private let xprotectBundle: URL

    @ObservationIgnored private var token: UUID?
    @ObservationIgnored private var task: Task<Void, Never>?

    public init(home: URL,
                signatures: any SignatureReading = CodeSignatureReader(),
                startupRoots: [(URL, StartupScope)]? = nil,
                policyPlists: [URL]? = nil,
                proxies: @escaping @Sendable () -> ProxySettings = { ProxySettings.current() },
                xprotectBundle: URL? = nil) {
        self.home = home
        self.signatures = signatures
        self.startupRoots = startupRoots ?? StartupItems.standardRoots(home: home)
        self.policyPlists = policyPlists ?? BrowserExtensionInspector.standardPolicyPlists(home: home)
        self.proxies = proxies
        self.xprotectBundle = xprotectBundle ?? XProtectStatus.defaultBundleURL
    }

    /// Runs every check off the main actor; replaces `findings` when done. A newer call cancels an older one.
    public func scan(apps: [InstalledApp]) {
        task?.cancel()
        let token = UUID()
        self.token = token
        phase = .working("Checking login programs…")
        let home = home, signatures = signatures, roots = startupRoots, policies = policyPlists
        let proxies = proxies, bundle = xprotectBundle
        task = Task.detached(priority: .utility) { [owner = self] in
            let persistence = PersistenceInspector.findings(
                items: StartupItems.list(roots: roots), home: home,
                exists: { FileManager.default.fileExists(atPath: $0) },
                arguments: PersistenceInspector.arguments(ofPlistAt:),
                signature: { signatures.read($0) })
            await owner.update(.working("Checking browser extensions…"), token: token)
            let extensions = BrowserExtensionInspector.findings(in: BrowserExtensionInspector.profiles(home: home))
                + BrowserExtensionInspector.policyFindings(plists: policies)
            await owner.update(.working("Checking app signatures…"), token: token)
            let appFindings = AppSignatureInspector.findings(apps: apps, signature: { signatures.read($0) })
            let network = proxies().finding.map { [$0] } ?? []
            let status = XProtectStatus.read(bundle: bundle)
            await owner.finish(persistence + extensions + appFindings + network, xprotect: status, token: token)
        }
    }

    public func cancel() {
        task?.cancel()
        task = nil
        token = nil
        if case .working = phase { phase = .idle }
    }

    private func update(_ value: CleanerService.Phase, token: UUID) {
        guard self.token == token else { return }
        phase = value
    }

    private func finish(_ found: [ProtectionFinding], xprotect status: XProtectStatus?, token: UUID) {
        guard self.token == token else { return }
        findings = Self.sorted(found)
        xprotect = status
        phase = .finished(Date())
    }

    private static func sorted(_ items: [ProtectionFinding]) -> [ProtectionFinding] {
        items.sorted { lhs, rhs in
            if lhs.level != rhs.level { return lhs.level > rhs.level }
            let lhsKind = FindingKind.allCases.firstIndex(of: lhs.kind) ?? 0
            let rhsKind = FindingKind.allCases.firstIndex(of: rhs.kind) ?? 0
            if lhsKind != rhsKind { return lhsKind < rhsKind }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
    }
}
