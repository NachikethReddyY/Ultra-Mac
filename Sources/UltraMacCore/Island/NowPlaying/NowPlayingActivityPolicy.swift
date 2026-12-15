import Foundation

/// Decides when the closed island shows the music activity.
///
/// It stays while something plays. When playback stops or pauses it stays
/// `idleGrace` seconds, with the bars at rest, then goes `linger` seconds later.
/// Pure, so the timing can be tested without a clock.
struct NowPlayingActivityPolicy {
    var idleGrace: TimeInterval = 10
    var linger: TimeInterval = 3

    enum Action: Equatable {
        case end
        /// Show it. `expiresAt` is set once it has been idle past the grace period.
        case show(expiresAt: Date?)
    }

    struct Plan: Equatable {
        var action: Action
        /// When to ask again, if the answer will change without any news.
        var wakeAt: Date?
    }

    private var idleSince: Date?
    /// A track that was paused before we started (macOS remembers the last
    /// one) is not news; only show after something has played.
    private var hasPlayed = false

    mutating func update(hasTrack: Bool, isPlaying: Bool, now: Date) -> Plan {
        guard hasTrack else {
            hasPlayed = false
            idleSince = nil
            return Plan(action: .end, wakeAt: nil)
        }
        if isPlaying {
            hasPlayed = true
            idleSince = nil
            return Plan(action: .show(expiresAt: nil), wakeAt: nil)
        }
        guard hasPlayed else { return Plan(action: .end, wakeAt: nil) }
        let since = idleSince ?? now
        idleSince = since
        let graceEnds = since.addingTimeInterval(idleGrace)
        if now < graceEnds { return Plan(action: .show(expiresAt: nil), wakeAt: graceEnds) }
        let expiry = graceEnds.addingTimeInterval(linger)
        if now >= expiry { return Plan(action: .end, wakeAt: nil) }
        return Plan(action: .show(expiresAt: expiry), wakeAt: expiry)
    }
}

/// The four bars next to the notch.
enum EqualiserBars {
    static let count = 4
    /// Bar heights at rest, as a fraction of the full height.
    static let resting: [Double] = [0.35, 0.35, 0.35, 0.35]

    /// Heights from 0.2 to 1 for each bar. Moving while `playing`, still otherwise.
    static func heights(at time: TimeInterval, playing: Bool) -> [Double] {
        guard playing else { return resting }
        return (0..<count).map { index in
            let phase = Double(index) * 1.7
            let slow = sin(time * (3.1 + Double(index) * 0.9) + phase)
            let fast = sin(time * (7.3 + Double(index) * 1.3) + phase * 2)
            let mix = (slow * 0.6 + fast * 0.4 + 1) / 2
            return 0.2 + 0.8 * min(1, max(0, mix))
        }
    }
}
