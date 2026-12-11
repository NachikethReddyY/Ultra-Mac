import AppKit
import Foundation
import OSLog

/// The two players the fallback can ask directly.
struct ScriptablePlayer: Equatable, Sendable {
    var bundleID: String
    /// The name AppleScript knows it by.
    var appName: String
    /// What to divide its `duration` by to get seconds (Spotify reports milliseconds).
    var durationDivisor: Double
    /// Spotify can say where the cover is; Music cannot without a heavy call.
    var reportsArtworkURL: Bool

    static let music = ScriptablePlayer(bundleID: "com.apple.Music", appName: "Music", durationDivisor: 1, reportsArtworkURL: false)
    static let spotify = ScriptablePlayer(bundleID: "com.spotify.client", appName: "Spotify", durationDivisor: 1000, reportsArtworkURL: true)
    static let all = [music, spotify]
}

/// The script text and the reply parsing for the fallback. Pure, for tests.
enum NowPlayingAppleScript {
    /// Separates the fields of the reply (ASCII 31, which no title contains).
    static let separator: Character = "\u{1F}"

    /// Asks one player what it is doing. Empty reply means stopped or nothing loaded.
    static func pollSource(for player: ScriptablePlayer) -> String {
        let artwork = player.reportsArtworkURL ? "my txt(artwork url of t)" : "\"\""
        return """
        on txt(v)
            try
                if v is missing value then return ""
                return v as text
            on error
                return ""
            end try
        end txt
        tell application "\(player.appName)"
            set d to ASCII character 31
            set s to my txt(player state)
            if s is "stopped" or s is "" then return ""
            try
                set t to current track
                return s & d & my txt(name of t) & d & my txt(artist of t) & d & my txt(album of t) & d & my txt(duration of t) & d & my txt(player position) & d & \(artwork)
            on error
                return ""
            end try
        end tell
        """
    }

    static func commandSource(_ command: NowPlayingCommand, app: String) -> String {
        let verb = switch command {
        case .play: "play"
        case .pause: "pause"
        case .togglePlayPause: "playpause"
        case .next: "next track"
        case .previous: "previous track"
        }
        return "tell application \"\(app)\" to \(verb)"
    }

    static func seekSource(to seconds: TimeInterval, app: String) -> String {
        // Fixed format with a dot: the script must not see the user's decimal comma.
        "tell application \"\(app)\" to set player position to \(String(format: "%.2f", max(0, seconds)))"
    }

    /// Reads one player's reply. Nil when it is empty or malformed.
    static func parse(_ reply: String, player: ScriptablePlayer, now: Date) -> NowPlayingInfo? {
        let fields = reply.split(separator: separator, omittingEmptySubsequences: false).map(String.init)
        guard fields.count >= 6 else { return nil }
        let state = fields[0].lowercased()
        let title = fields[1]
        guard !title.isEmpty, state != "stopped" else { return nil }
        let rawDuration = number(fields[4]).map { $0 / player.durationDivisor }
        let duration = rawDuration.flatMap { $0 >= 1 ? $0 : nil }
        let playing = state == "playing"
        let artwork = fields.count > 6 ? URL(string: fields[6]).flatMap { $0.scheme == "https" ? $0 : nil } : nil
        return NowPlayingInfo(
            title: title, artist: fields[2], album: fields[3], duration: duration,
            elapsedAtTimestamp: number(fields[5]) ?? 0, timestamp: now,
            isPlaying: playing, bundleID: player.bundleID, artworkURL: artwork
        )
    }

    /// Of the players that answered, the one to show: what is playing wins,
    /// then the first that is paused (Music before Spotify).
    static func choose(_ infos: [NowPlayingInfo]) -> NowPlayingInfo? {
        infos.first { $0.isPlaying } ?? infos.first
    }

    /// AppleScript can print decimals with a comma in some languages.
    private static func number(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }
}

/// Fallback backend: polls Music and Spotify with AppleScript. It only knows
/// those two players, and needs the Automation permission for each.
@MainActor
final class AppleScriptNowPlayingBackend: NowPlayingBackend {
    private nonisolated static let log = Logger(subsystem: "com.funmac.app", category: "Island")
    /// AppleScript runs one at a time, away from the main thread.
    private nonisolated static let queue = DispatchQueue(label: "com.funmac.island.nowplaying.applescript", qos: .utility)

    var onUpdate: (@MainActor (NowPlayingInfo?) -> Void)?
    var onFailure: (@MainActor () -> Void)?

    private let interval: TimeInterval
    private var timer: Timer?
    private var isPolling = false
    private var last: NowPlayingInfo?
    /// Players the user refused Automation for. Asking again every 2s would be rude.
    private var denied: Set<String> = []
    private var artworkCache: (url: URL, data: Data)?
    private var artworkFetch: Task<Void, Never>?

    init(interval: TimeInterval = 2) {
        self.interval = interval
    }

    func start() {
        guard timer == nil else { return }
        poll()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        artworkFetch?.cancel()
        artworkFetch = nil
        last = nil
    }

    func send(_ command: NowPlayingCommand) {
        guard let player = target() else { return }
        execute(NowPlayingAppleScript.commandSource(command, app: player.appName))
    }

    func seek(to seconds: TimeInterval) {
        guard let player = target() else { return }
        execute(NowPlayingAppleScript.seekSource(to: seconds, app: player.appName))
    }

    // MARK: Polling

    private func runningPlayers() -> [ScriptablePlayer] {
        ScriptablePlayer.all.filter { player in
            !denied.contains(player.bundleID)
                && !NSRunningApplication.runningApplications(withBundleIdentifier: player.bundleID).isEmpty
        }
    }

    /// Which player a command goes to: the one on screen, else any that is open.
    private func target() -> ScriptablePlayer? {
        if let last, let player = ScriptablePlayer.all.first(where: { $0.bundleID == last.bundleID }) { return player }
        return runningPlayers().first
    }

    private func poll() {
        guard !isPolling else { return }
        // Asking an app that is not open would launch it, so only ask open ones.
        let players = runningPlayers()
        guard !players.isEmpty else {
            publish(nil)
            return
        }
        isPolling = true
        let now = Date()
        Self.queue.async {
            let results = players.map { player -> (ScriptablePlayer, Result<String, ScriptFailure>) in
                (player, Self.evaluate(NowPlayingAppleScript.pollSource(for: player)))
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.finishPoll(results, at: now) }
            }
        }
    }

    private func finishPoll(_ results: [(ScriptablePlayer, Result<String, ScriptFailure>)], at now: Date) {
        isPolling = false
        guard timer != nil else { return }  // stopped while the script ran
        var infos: [NowPlayingInfo] = []
        for (player, result) in results {
            switch result {
            case .success(let reply):
                if let info = NowPlayingAppleScript.parse(reply, player: player, now: now) { infos.append(info) }
            case .failure(let failure):
                if failure.code == Self.notAuthorized {
                    denied.insert(player.bundleID)
                    Self.log.notice("no Automation permission for \(player.appName, privacy: .public); not showing it in the island")
                } else {
                    Self.log.notice("\(player.appName, privacy: .public) script failed: \(failure.message, privacy: .public)")
                }
            }
        }
        publish(NowPlayingAppleScript.choose(infos))
    }

    private func publish(_ info: NowPlayingInfo?) {
        var info = info
        if var current = info {
            if let url = current.artworkURL {
                if let cached = artworkCache, cached.url == url {
                    current.artworkData = cached.data
                } else {
                    fetchArtwork(url)
                }
            }
            info = current
        }
        last = info
        onUpdate?(info)
    }

    private func fetchArtwork(_ url: URL) {
        artworkFetch?.cancel()
        artworkFetch = Task { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: url), !Task.isCancelled, !data.isEmpty else { return }
            guard let self, self.timer != nil else { return }
            self.artworkCache = (url, data)
            if var current = self.last, current.artworkURL == url {
                current.artworkData = data
                self.last = current
                self.onUpdate?(current)
            }
        }
    }

    // MARK: Running scripts

    private nonisolated static let notAuthorized = -1743

    struct ScriptFailure: Error, Sendable {
        var code: Int
        var message: String
    }

    /// Runs on `queue`, never the main thread.
    private nonisolated static func evaluate(_ source: String) -> Result<String, ScriptFailure> {
        guard let script = NSAppleScript(source: source) else {
            return .failure(ScriptFailure(code: 0, message: "script did not compile"))
        }
        var error: NSDictionary?
        let descriptor = script.executeAndReturnError(&error)
        if let error {
            return .failure(ScriptFailure(
                code: error[NSAppleScript.errorNumber] as? Int ?? 0,
                message: error[NSAppleScript.errorMessage] as? String ?? "unknown error"
            ))
        }
        return .success(descriptor.stringValue ?? "")
    }

    /// Runs a command, then polls at once so the island does not wait two seconds.
    private func execute(_ source: String) {
        Self.queue.async {
            if case .failure(let failure) = Self.evaluate(source) {
                Self.log.notice("player command failed: \(failure.message, privacy: .public)")
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.poll() }
            }
        }
    }
}
