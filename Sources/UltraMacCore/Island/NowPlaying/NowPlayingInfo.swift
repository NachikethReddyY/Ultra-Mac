import Foundation

/// What is playing, as a backend reported it at `timestamp`.
public struct NowPlayingInfo: Equatable, Sendable {
    public var title: String
    public var artist: String
    public var album: String
    /// Seconds. Nil for live streams, or when the player does not say.
    public var duration: TimeInterval?
    /// Seconds played at `timestamp`.
    public var elapsedAtTimestamp: TimeInterval
    public var timestamp: Date
    public var isPlaying: Bool
    /// 1 at normal speed, 0 while paused.
    public var playbackRate: Double
    /// The app that owns the playback, not a helper process of it.
    public var bundleID: String
    /// Encoded image bytes (JPEG, PNG, TIFF), when the player has artwork.
    public var artworkData: Data?
    /// Where artwork can be fetched, for players that only give a link.
    public var artworkURL: URL?

    public init(
        title: String, artist: String = "", album: String = "",
        duration: TimeInterval? = nil, elapsedAtTimestamp: TimeInterval = 0, timestamp: Date,
        isPlaying: Bool, playbackRate: Double? = nil, bundleID: String,
        artworkData: Data? = nil, artworkURL: URL? = nil
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.elapsedAtTimestamp = elapsedAtTimestamp
        self.timestamp = timestamp
        self.isPlaying = isPlaying
        self.playbackRate = playbackRate ?? (isPlaying ? 1 : 0)
        self.bundleID = bundleID
        self.artworkData = artworkData
        self.artworkURL = artworkURL
    }

    /// The adapter also reports short notification sounds from browser tabs.
    /// Keep this separate from duration, which normalises subsecond values to nil.
    var isAlertSound = false

    /// Same song? Used to keep artwork across updates that arrive without it.
    public var trackKey: String { "\(bundleID)\u{1F}\(title)\u{1F}\(artist)\u{1F}\(album)" }

    /// Seconds played at `now`, moving on from `timestamp` at the playback rate.
    public func elapsed(at now: Date) -> TimeInterval {
        NowPlayingTimeline.elapsed(
            base: elapsedAtTimestamp, at: timestamp, rate: isPlaying ? playbackRate : 0,
            duration: duration, now: now
        )
    }
}

/// What the island can ask a player to do.
public enum NowPlayingCommand: Sendable {
    case play, pause, togglePlayPause, next, previous

    /// The number the MediaRemote adapter's `send` command takes.
    var mediaRemoteID: Int {
        switch self {
        case .play: 0
        case .pause: 1
        case .togglePlayPause: 2
        case .next: 4
        case .previous: 5
        }
    }
}

/// Playback time maths, kept pure so it can be tested.
public enum NowPlayingTimeline {
    /// Extrapolates the elapsed time to `now`, never below zero or past the end.
    public static func elapsed(
        base: TimeInterval, at timestamp: Date, rate: Double, duration: TimeInterval?, now: Date
    ) -> TimeInterval {
        var value = base + max(0, now.timeIntervalSince(timestamp)) * max(0, rate)
        if let duration, duration > 0 { value = min(value, duration) }
        return max(0, value)
    }

    /// 0 to 1 through the track, or nil when the length is unknown.
    public static func fraction(elapsed: TimeInterval, duration: TimeInterval?) -> Double? {
        guard let duration, duration > 0 else { return nil }
        return min(1, max(0, elapsed / duration))
    }
}

/// "3:07" or "1:02:09", for the scrubber labels.
public enum NowPlayingTimeFormat {
    public static func clock(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "0:00" }
        let total = Int(max(0, seconds).rounded(.down))
        let (hours, minutes, secs) = (total / 3600, total / 60 % 60, total % 60)
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, secs) }
        return String(format: "%d:%02d", minutes, secs)
    }

    /// "-3:07": time left, rounded up so it reaches zero with the track.
    public static func remaining(elapsed: TimeInterval, duration: TimeInterval) -> String {
        let left = max(0, duration - elapsed)
        return "-" + clock(left.rounded(.up))
    }
}
