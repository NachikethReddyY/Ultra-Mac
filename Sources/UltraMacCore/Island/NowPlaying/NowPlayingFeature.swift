import Foundation
import OSLog
import SwiftUI

/// Dynamic Island: what is playing. Posts a small artwork-and-bars activity
/// beside the notch while music plays, and registers the player page.
@MainActor
final class NowPlayingFeature: IslandFeature {
    private nonisolated static let log = Logger(subsystem: "com.funmac.app", category: "Island")
    static let activityID = "nowPlaying"

    private var service: NowPlayingService?
    private weak var center: IslandCenter?
    private var policy = NowPlayingActivityPolicy()
    /// What is on the island now, so an unchanged plan posts nothing.
    private var shown: NowPlayingActivityPolicy.Action = .end
    private var wakeTimer: Timer?

    func isEnabled(in settings: IslandSettings) -> Bool { settings.showsNowPlaying }

    func start(center: IslandCenter) {
        guard service == nil else { return }
        let service = NowPlayingService()
        self.service = service
        self.center = center
        policy = NowPlayingActivityPolicy()
        shown = .end

        center.register(IslandTab(id: IslandTabID.nowPlaying, title: "Now Playing", symbol: "music.note", order: 0, tint: IslandStyle.pink) { [weak center] in
            NowPlayingTabView(service: service) { center?.close() }
        })
        center.register(widget: NowPlayingWidget.make(service: service, center: center))
        service.didUpdate = { [weak self] in self?.refresh() }
        service.start()
        Self.log.notice("Now Playing started via \(service.backendName, privacy: .public)")
    }

    func stop() {
        wakeTimer?.invalidate()
        wakeTimer = nil
        service?.didUpdate = nil
        service?.stop()
        service = nil
        center?.end(Self.activityID)
        center?.unregister(tab: IslandTabID.nowPlaying)
        center?.unregister(widget: NowPlayingWidget.id)
        center = nil
        shown = .end
    }

    /// Posts, updates or ends the activity to match what the policy says.
    private func refresh() {
        guard let service, let center else { return }
        let now = Date()
        let plan = policy.update(hasTrack: service.hasTrack, isPlaying: service.isPlaying, now: now)
        if plan.action != shown {
            switch plan.action {
            case .end:
                center.end(Self.activityID)
            case .show(let expiresAt):
                center.post(makeActivity(service: service, expiresAt: expiresAt))
            }
            shown = plan.action
        }
        scheduleWake(at: plan.wakeAt)
    }

    private func scheduleWake(at date: Date?) {
        wakeTimer?.invalidate()
        wakeTimer = nil
        guard let date else { return }
        wakeTimer = Timer.scheduledTimer(withTimeInterval: max(0.05, date.timeIntervalSinceNow), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    /// The views read the service themselves, so they stay current without a new post.
    private func makeActivity(service: NowPlayingService, expiresAt: Date?) -> IslandActivity {
        IslandActivity(
            id: Self.activityID,
            kind: .media,
            leading: NowPlayingArtworkView(service: service, size: 22, cornerRadius: 6),
            trailing: NowPlayingEqualiser(service: service),
            expiresAt: expiresAt,
            tabID: IslandTabID.nowPlaying
        )
    }
}
