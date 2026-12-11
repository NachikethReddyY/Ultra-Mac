import AppKit
import ApplicationServices
import Foundation
import OSLog

/// Replaces the macOS volume, brightness and keyboard-light overlays with the
/// island. It takes the media keys with an event tap, makes the change itself
/// and shows it next to the notch.
///
/// It needs Accessibility to create the tap. Without it, or when a private API
/// it relies on is missing, it does nothing and macOS keeps its own HUD.
@MainActor
final class SystemHUDFeature: IslandFeature {
    private static let log = Logger(subsystem: "com.funmac.app", category: "Island")
    /// The one id every HUD uses, so a new one replaces the one on screen.
    static let activityID = "hud"
    /// How long the HUD stays after the last change.
    static let lifetime: TimeInterval = 1.6

    private weak var center: IslandCenter?
    private var tap: (any HUDKeyTapping)?
    private var controller: SystemHUDController?
    private let observer = HUDVolumeObserver()
    private let feedback = HUDVolumeFeedback()
    private var observers: [NSObjectProtocol] = []
    private var isStarted = false
    private var loggedMissingAccessibility = false

    typealias Backends = (volume: any HUDVolumeBackend, display: any HUDLevelBackend, keyboard: any HUDLevelBackend)

    private let makeTap: () -> any HUDKeyTapping
    private let isTrusted: () -> Bool
    private let makeBackends: () -> Backends
    private let requestTrust: () -> Void

    init(
        makeTap: @escaping () -> any HUDKeyTapping = { CGHUDKeyTap() },
        isTrusted: @escaping () -> Bool = { AXIsProcessTrusted() },
        makeBackends: @escaping () -> Backends = { (CoreAudioVolume(), DisplayServicesBrightness(), KeyboardBacklight()) },
        // Shows the system Accessibility prompt at most once per launch,
        // shared with Poke so the user never sees two.
        requestTrust: @escaping () -> Void = { _ = PresentationMode.requestAccessibility() }
    ) {
        self.makeTap = makeTap
        self.isTrusted = isTrusted
        self.makeBackends = makeBackends
        self.requestTrust = requestTrust
    }

    func isEnabled(in settings: IslandSettings) -> Bool { settings.replacesSystemHUD }

    func start(center: IslandCenter) {
        guard !isStarted else { return }
        isStarted = true
        self.center = center
        activate()
        // Without Accessibility macOS keeps its own HUD, so ask once.
        if tap == nil, !isTrusted() { requestTrust() }

        // Accessibility can be granted at any time; notice when it arrives and
        // when the app comes to the front.
        observers.append(DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main
        ) { [weak self] _ in
            // The trust flag updates a moment after the notification.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated { self?.activate() } }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.activate() }
        })
    }

    func stop() {
        isStarted = false
        // Give the keys back before anything else.
        tap?.stop()
        tap = nil
        observer.stop()
        controller = nil
        for token in observers {
            DistributedNotificationCenter.default().removeObserver(token)
            NotificationCenter.default.removeObserver(token)
        }
        observers = []
        center?.end(Self.activityID)
        center = nil
    }

    /// Installs the tap if it is not already there and Accessibility is granted.
    private func activate() {
        guard isStarted, tap == nil else { return }
        guard isTrusted() else {
            if !loggedMissingAccessibility {
                Self.log.notice("HUD: Accessibility not granted; macOS keeps its own volume and brightness HUD")
                loggedMissingAccessibility = true
            }
            return
        }

        let backends = makeBackends()
        let controller = SystemHUDController(
            volume: backends.volume,
            display: backends.display,
            keyboard: backends.keyboard,
            present: { [weak self] reading in self?.show(reading) },
            playFeedback: { [feedback] in feedback.play() }
        )
        let tap = makeTap()
        let started = tap.start { [weak controller] event, flags in
            controller?.handle(event, fine: HUDKeyDecoder.isFineStep(flags)) ?? .pass
        }
        guard started else {
            Self.log.error("HUD: could not create the media-key tap; macOS keeps its own HUD")
            return
        }
        self.controller = controller
        self.tap = tap
        loggedMissingAccessibility = false

        observer.start(
            onVolumeChange: { [weak controller] in controller?.volumeMayHaveChanged() },
            onDeviceChange: { [weak controller] in controller?.resync() }
        )
        Self.log.notice("HUD: replacing the system volume, brightness and keyboard light HUD")
    }

    private func show(_ reading: HUDReading) {
        guard let center else { return }
        center.post(IslandActivity.transient(
            id: Self.activityID, kind: .hud, seconds: Self.lifetime,
            leading: { HUDGlyph(reading: reading) },
            trailing: { HUDPercent(reading: reading) }
        ).detail(HUDLevel(reading: reading)))
    }
}
