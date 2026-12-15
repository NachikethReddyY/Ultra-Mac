import AppKit
import Foundation
import OSLog

// Now Playing through ungive/mediaremote-adapter (BSD-3-Clause, see
// THIRD_PARTY_NOTICES.md). From macOS 15.4 only Apple-signed processes may use
// MediaRemote, so the adapter runs inside /usr/bin/perl, which is one, and
// prints what it sees as JSON lines. The pieces below are split so the parsing
// and restart rules can be tested without starting a process.

// MARK: - Finding the adapter

/// Where the perl script and the framework it loads are.
struct MediaRemoteAdapterLocation: Equatable, Sendable {
    var script: URL
    var framework: URL

    static let folderName = "MediaRemoteAdapter"
    /// This file's path when it was built, to find the repository from a dev build.
    private static let thisFile = #filePath

    /// The first folder that holds both the script and the framework.
    static func locate(in folders: [URL], fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> Self? {
        for folder in folders {
            let script = folder.appendingPathComponent("mediaremote-adapter.pl")
            let framework = folder.appendingPathComponent("MediaRemoteAdapter.framework")
            if fileExists(script.path), fileExists(framework.appendingPathComponent("MediaRemoteAdapter").path) {
                return Self(script: script, framework: framework)
            }
        }
        return nil
    }

    /// The app bundle first, then an override for experiments, then the
    /// repository copy so `swift run` finds it too.
    static func defaultFolders(
        resources: URL? = Bundle.main.resourceURL,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        sourceFile: String = MediaRemoteAdapterLocation.thisFile
    ) -> [URL] {
        var folders: [URL] = []
        if let resources { folders.append(resources.appendingPathComponent(folderName)) }
        if let override = environment["FUNMAC_MEDIAREMOTE_ADAPTER_DIR"], !override.isEmpty {
            folders.append(URL(fileURLWithPath: override))
        }
        // …/Sources/UltraMacCore/Island/NowPlaying/<file> -> the repository root.
        var root = URL(fileURLWithPath: sourceFile)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        folders.append(root.appendingPathComponent("Resources").appendingPathComponent(folderName))
        return folders
    }
}

// MARK: - Reading the stream

/// Cuts a byte stream into lines. A line can arrive in many pieces, since an
/// update with artwork is several hundred kilobytes.
struct LineBuffer {
    private var pending = Data()
    /// More than this without a newline is not something the adapter prints.
    static let limit = 32 * 1024 * 1024

    mutating func append(_ chunk: Data) -> [Data] {
        pending.append(chunk)
        var lines: [Data] = []
        while let newline = pending.firstIndex(of: 0x0A) {
            let line = pending[pending.startIndex..<newline]
            if !line.isEmpty { lines.append(Data(line)) }
            pending = Data(pending[pending.index(after: newline)...])
        }
        if pending.count > Self.limit { pending = Data() }
        return lines
    }
}

/// Turns the adapter's `stream --micros` lines into `NowPlayingInfo`.
///
/// Each line is `{"type":"data","diff":Bool,"payload":{…}}`. A payload with
/// `diff` false is the whole state; with `diff` true it holds only the keys that
/// changed, and a null value means the key went away.
struct MediaRemoteStreamDecoder {
    enum Event: Equatable {
        /// What is playing now, or nil when no player is reporting anything.
        case info(NowPlayingInfo?)
        /// Not a data line, or not readable.
        case ignored
    }

    private var payload: [String: Any] = [:]

    mutating func ingest(_ line: Data, now: Date = Date()) -> Event {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              object["type"] as? String == "data",
              let update = object["payload"] as? [String: Any]
        else { return .ignored }
        if object["diff"] as? Bool == true {
            for (key, value) in update {
                if value is NSNull { payload[key] = nil } else { payload[key] = value }
            }
        } else {
            payload = update.filter { !($0.value is NSNull) }
        }
        return .info(Self.info(from: payload, now: now))
    }

    /// Reads the keys Ultra Mac uses. Nil without a title or an owning app.
    static func info(from payload: [String: Any], now: Date) -> NowPlayingInfo? {
        guard let title = payload["title"] as? String, !title.isEmpty else { return nil }
        // A browser plays through a helper process; the parent is the app to show.
        let owner = [payload["parentApplicationBundleIdentifier"], payload["bundleIdentifier"]]
            .compactMap { $0 as? String }
            .first { !$0.isEmpty }
        guard let bundleID = owner else { return nil }

        let isPlaying = (payload["playing"] as? Bool) ?? ((number(payload["playbackRate"]) ?? 0) > 0)
        let rate = number(payload["playbackRate"]).flatMap { $0 > 0 ? $0 : nil } ?? (isPlaying ? 1 : 0)
        // Players report 0 or a fraction of a second when the length is unknown.
        let duration = number(payload["durationMicros"]).map { $0 / 1_000_000 }.flatMap { $0 >= 1 ? $0 : nil }
        let timestamp = number(payload["timestampEpochMicros"]).map { Date(timeIntervalSince1970: $0 / 1_000_000) } ?? now
        let artwork = (payload["artworkData"] as? String).flatMap { Data(base64Encoded: $0) }.flatMap { $0.isEmpty ? nil : $0 }

        var info = NowPlayingInfo(
            title: title,
            artist: payload["artist"] as? String ?? "",
            album: payload["album"] as? String ?? "",
            duration: duration,
            elapsedAtTimestamp: (number(payload["elapsedTimeMicros"]) ?? 0) / 1_000_000,
            timestamp: timestamp,
            isPlaying: isPlaying,
            playbackRate: rate,
            bundleID: bundleID,
            artworkData: artwork
        )
        let source = bundleID.lowercased()
        let micros = number(payload["durationMicros"]) ?? 0
        let bare = info.artist.isEmpty && info.album.isEmpty && artwork == nil
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let alertName = ["notification", "notification sound", "notifications", "message received"].contains(name)
        // A browser may publish only the tab title first, before the duration arrives.
        let whatsapp = source == "net.whatsapp.whatsapp" || source == "net.whatsapp.whatsapp.shared"
            || name.range(of: #"^(\(\d+\)\s*)?whatsapp( web)?$"#, options: .regularExpression) != nil
        info.isAlertSound = ["com.apple.notificationcenterui", "com.apple.usernotificationsd"].contains(source)
            || (whatsapp && micros <= 3_000_000 && info.artist.isEmpty && info.album.isEmpty)
            || (bare && micros > 0 && micros <= 3_000_000)
            || (bare && micros <= 0 && alertName)
        return info
    }

    private static func number(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue
    }
}

// MARK: - Restarting

/// How long to wait before starting the adapter again, and when to stop trying.
///
/// The adapter's own advice is not to start it again after a fatal error, so
/// quick repeated deaths end in `giveUp` and the AppleScript fallback takes over.
struct NowPlayingRestartPolicy {
    var baseDelay: TimeInterval = 1
    var maxDelay: TimeInterval = 30
    /// A run this long counts as healthy and forgives earlier failures.
    var healthyAfter: TimeInterval = 10
    var maxQuickFailures = 4

    enum Decision: Equatable {
        case restart(after: TimeInterval)
        case giveUp
    }

    private(set) var quickFailures = 0

    mutating func processEnded(aliveFor seconds: TimeInterval) -> Decision {
        if seconds >= healthyAfter {
            quickFailures = 0
            return .restart(after: baseDelay)
        }
        quickFailures += 1
        if quickFailures > maxQuickFailures { return .giveUp }
        return .restart(after: min(maxDelay, baseDelay * pow(2, Double(quickFailures - 1))))
    }
}

// MARK: - The backend

/// Runs `perl mediaremote-adapter.pl <framework> stream` and relays what it prints.
@MainActor
final class MediaRemoteAdapterBackend: NowPlayingBackend {
    private nonisolated static let log = Logger(subsystem: "com.funmac.app", category: "Island")
    private nonisolated static let perl = URL(fileURLWithPath: "/usr/bin/perl")
    /// Commands run here, so a slow one never holds up the main thread.
    private nonisolated static let commandQueue = DispatchQueue(label: "com.funmac.island.nowplaying.commands", qos: .userInitiated)

    var onUpdate: (@MainActor (NowPlayingInfo?) -> Void)?
    var onFailure: (@MainActor () -> Void)?

    private let location: MediaRemoteAdapterLocation
    private var policy: NowPlayingRestartPolicy
    private var process: Process?
    private var startedAt: Date?
    /// Bumped on every start and stop, so late callbacks from an old run are ignored.
    private var generation = 0
    private var restartTask: Task<Void, Never>?
    private var terminationObserver: NSObjectProtocol?
    private var isRunning = false

    init(location: MediaRemoteAdapterLocation, policy: NowPlayingRestartPolicy = NowPlayingRestartPolicy()) {
        self.location = location
        self.policy = policy
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        // A child process must not outlive the app, even on a plain quit.
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
        launch()
    }

    func stop() {
        isRunning = false
        generation += 1
        restartTask?.cancel()
        restartTask = nil
        if let terminationObserver { NotificationCenter.default.removeObserver(terminationObserver) }
        terminationObserver = nil
        if let process {
            (process.standardOutput as? Pipe)?.fileHandleForReading.readabilityHandler = nil
            (process.standardError as? Pipe)?.fileHandleForReading.readabilityHandler = nil
            process.terminationHandler = nil
            if process.isRunning { process.terminate() }
        }
        process = nil
    }

    func send(_ command: NowPlayingCommand) {
        run(["send", String(command.mediaRemoteID)])
    }

    func seek(to seconds: TimeInterval) {
        run(["seek", String(Int((max(0, seconds) * 1_000_000).rounded()))])
    }

    // MARK: Streaming

    private func launch() {
        guard isRunning else { return }
        generation += 1
        let generation = generation
        let process = Process()
        process.executableURL = Self.perl
        process.arguments = [location.script.path, location.framework.path, "stream", "--micros", "--debounce=100"]
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = FileHandle.nullDevice

        let reader = StreamReader { [weak self] event in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.receive(event, generation: generation) }
            }
        }
        output.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil  // end of stream
            } else {
                reader.feed(chunk)
            }
        }
        errors.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
            } else if let text = String(data: chunk.prefix(2000), encoding: .utf8) {
                // Every stderr line is a message from the adapter; non-fatal unless it exits.
                Self.log.notice("mediaremote-adapter: \(text.trimmingCharacters(in: .whitespacesAndNewlines), privacy: .public)")
            }
        }
        process.terminationHandler = { [weak self] finished in
            let status = finished.terminationStatus
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.ended(generation: generation, status: status) }
            }
        }
        do {
            try process.run()
            self.process = process
            startedAt = Date()
        } catch {
            Self.log.error("could not start mediaremote-adapter: \(error.localizedDescription, privacy: .public)")
            output.fileHandleForReading.readabilityHandler = nil
            errors.fileHandleForReading.readabilityHandler = nil
            handleExit(aliveFor: 0)
        }
    }

    private func receive(_ event: MediaRemoteStreamDecoder.Event, generation: Int) {
        guard generation == self.generation, case .info(let info) = event else { return }
        onUpdate?(info)
    }

    private func ended(generation: Int, status: Int32) {
        guard generation == self.generation, isRunning else { return }
        Self.log.notice("mediaremote-adapter exited with status \(status)")
        (process?.standardOutput as? Pipe)?.fileHandleForReading.readabilityHandler = nil
        (process?.standardError as? Pipe)?.fileHandleForReading.readabilityHandler = nil
        process = nil
        onUpdate?(nil)
        handleExit(aliveFor: startedAt.map { Date().timeIntervalSince($0) } ?? 0)
    }

    private func handleExit(aliveFor seconds: TimeInterval) {
        switch policy.processEnded(aliveFor: seconds) {
        case .giveUp:
            Self.log.error("mediaremote-adapter keeps failing; giving up")
            isRunning = false
            onFailure?()
        case .restart(let delay):
            restartTask?.cancel()
            restartTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                self?.launch()
            }
        }
    }

    // MARK: One-off commands

    /// Runs `perl mediaremote-adapter.pl <framework> <arguments>` and forgets it.
    private func run(_ arguments: [String]) {
        let location = location
        Self.commandQueue.async {
            let process = Process()
            process.executableURL = Self.perl
            process.arguments = [location.script.path, location.framework.path] + arguments
            let errors = Pipe()
            process.standardOutput = FileHandle.nullDevice
            process.standardError = errors
            process.standardInput = FileHandle.nullDevice
            do {
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus != 0 {
                    let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile().prefix(500), as: UTF8.self)
                    Self.log.notice("mediaremote-adapter \(arguments.first ?? "", privacy: .public) failed: \(message, privacy: .public)")
                }
            } catch {
                Self.log.error("could not run mediaremote-adapter: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}

/// Lives on the pipe's reader thread: buffers bytes, decodes lines, reports events.
private final class StreamReader: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = LineBuffer()
    private var decoder = MediaRemoteStreamDecoder()
    private let report: @Sendable (MediaRemoteStreamDecoder.Event) -> Void

    init(report: @escaping @Sendable (MediaRemoteStreamDecoder.Event) -> Void) {
        self.report = report
    }

    func feed(_ chunk: Data) {
        lock.lock()
        defer { lock.unlock() }
        for line in buffer.append(chunk) {
            let event = decoder.ingest(line)
            if event != .ignored { report(event) }
        }
    }
}
