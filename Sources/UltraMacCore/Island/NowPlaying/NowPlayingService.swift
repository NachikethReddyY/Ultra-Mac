import AppKit
import Foundation
import Observation
import OSLog

/// Where now-playing information comes from and where commands go.
@MainActor
protocol NowPlayingBackend: AnyObject {
    /// Called with what is playing now, or nil when nothing is.
    var onUpdate: (@MainActor (NowPlayingInfo?) -> Void)? { get set }
    /// Called once if the backend has given up for good.
    var onFailure: (@MainActor () -> Void)? { get set }
    func start()
    func stop()
    func send(_ command: NowPlayingCommand)
    func seek(to seconds: TimeInterval)
}

/// What is playing on this Mac, and the controls for it.
///
/// Reads through the bundled MediaRemote adapter when it is there; otherwise, or
/// if the adapter keeps failing, it polls Music and Spotify with AppleScript.
/// Views read the properties and redraw; to show a moving position, call
/// `elapsed(at:)` inside a `TimelineView`.
@MainActor
@Observable
public final class NowPlayingService {
    private nonisolated static let log = Logger(subsystem: "com.funmac.app", category: "Island")

    /// The song now playing or paused, or nil when no player is reporting one.
    public private(set) var info: NowPlayingInfo?
    /// Cover art for the current song, when the player gave some.
    public private(set) var artwork: NSImage?
    /// The icon of the app playing, for songs without artwork.
    public private(set) var sourceIcon: NSImage?
    /// Which backend is feeding the service, for diagnostics.
    public private(set) var backendName = "none"

    public var title: String { info?.title ?? "" }
    public var artist: String { info?.artist ?? "" }
    public var album: String { info?.album ?? "" }
    public var duration: TimeInterval? { info?.duration }
    /// Seconds played as of `timestamp`.
    public var elapsedAtTimestamp: TimeInterval { info?.elapsedAtTimestamp ?? 0 }
    public var timestamp: Date { info?.timestamp ?? .distantPast }
    public var playbackRate: Double { info?.playbackRate ?? 0 }
    public var isPlaying: Bool { info?.isPlaying ?? false }
    public var sourceBundleID: String? { info?.bundleID }
    public var hasTrack: Bool { info != nil }

    /// Called after every update that changed something.
    @ObservationIgnored var didUpdate: (() -> Void)?

    @ObservationIgnored private let makePrimary: () -> NowPlayingBackend?
    @ObservationIgnored private let makeFallback: () -> NowPlayingBackend
    @ObservationIgnored private let iconProvider: (String) -> NSImage?
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private var backend: NowPlayingBackend?
    @ObservationIgnored private var artworkSource: (trackKey: String, data: Data)?
    @ObservationIgnored private var isStarted = false

    /// The usual setup: the bundled adapter, then AppleScript.
    public convenience init() {
        self.init(
            makePrimary: {
                MediaRemoteAdapterLocation.locate(in: MediaRemoteAdapterLocation.defaultFolders())
                    .map { MediaRemoteAdapterBackend(location: $0) }
            },
            makeFallback: { AppleScriptNowPlayingBackend() },
            iconProvider: NowPlayingService.appIcon(for:),
            clock: Date.init
        )
    }

    init(
        makePrimary: @escaping () -> NowPlayingBackend?,
        makeFallback: @escaping () -> NowPlayingBackend,
        iconProvider: @escaping (String) -> NSImage? = { _ in nil },
        clock: @escaping () -> Date = Date.init
    ) {
        self.makePrimary = makePrimary
        self.makeFallback = makeFallback
        self.iconProvider = iconProvider
        self.clock = clock
    }

    // MARK: Lifecycle

    public func start() {
        guard !isStarted else { return }
        isStarted = true
        if let primary = makePrimary() {
            use(primary, name: "mediaremote-adapter")
        } else {
            Self.log.notice("MediaRemote adapter not found; Now Playing falls back to AppleScript (Music, Spotify)")
            use(makeFallback(), name: "applescript")
        }
    }

    public func stop() {
        guard isStarted else { return }
        isStarted = false
        backend?.stop()
        backend = nil
        backendName = "none"
        apply(nil)
    }

    private func use(_ new: NowPlayingBackend, name: String) {
        backend = new
        backendName = name
        new.onUpdate = { [weak self] info in self?.apply(info) }
        new.onFailure = { [weak self, weak new] in
            guard let self, let new, self.backend === new else { return }
            self.switchToFallback()
        }
        new.start()
    }

    private func switchToFallback() {
        Self.log.notice("MediaRemote adapter failed; Now Playing falls back to AppleScript (Music, Spotify)")
        backend?.stop()
        use(makeFallback(), name: "applescript")
    }

    // MARK: Commands

    public func togglePlayPause() {
        if var current = info {
            // Show the change at once; the player's own report follows and corrects it.
            let now = clock()
            current.elapsedAtTimestamp = current.elapsed(at: now)
            current.timestamp = now
            current.isPlaying.toggle()
            current.playbackRate = current.isPlaying ? 1 : 0
            apply(current)
        }
        backend?.send(.togglePlayPause)
    }

    public func next() { backend?.send(.next) }
    public func previous() { backend?.send(.previous) }

    public func seek(to seconds: TimeInterval) {
        guard var current = info else { return }
        let target = min(max(0, seconds), current.duration ?? .infinity)
        current.elapsedAtTimestamp = target
        current.timestamp = clock()
        apply(current)
        backend?.seek(to: target)
    }

    /// Seconds played at `date`, moving on from the last report while playing.
    public func elapsed(at date: Date) -> TimeInterval {
        info?.elapsed(at: date) ?? 0
    }

    /// Brings the playing app to the front.
    public func activateSource() {
        guard let bundleID = sourceBundleID else { return }
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
            app.activate()
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    // MARK: Updates

    func apply(_ incoming: NowPlayingInfo?) {
        let new = incoming?.isAlertSound == true ? nil : incoming
        let previous = info
        updateArtwork(for: new)
        if previous?.bundleID != new?.bundleID {
            sourceIcon = new.flatMap { iconProvider($0.bundleID) }
        }
        guard new != previous else { return }
        info = new
        didUpdate?()
    }

    /// Decodes the image only when the bytes change, and keeps it across updates
    /// of the same song that arrive without it (artwork often loads late).
    private func updateArtwork(for new: NowPlayingInfo?) {
        guard let new else {
            artwork = nil
            artworkSource = nil
            return
        }
        if let data = new.artworkData {
            guard artworkSource?.data != data || artworkSource?.trackKey != new.trackKey else { return }
            artwork = NSImage(data: data)
            artworkSource = artwork == nil ? nil : (new.trackKey, data)
        } else if artworkSource?.trackKey != new.trackKey {
            artwork = nil
            artworkSource = nil
        }
    }

    private static func appIcon(for bundleID: String) -> NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}
