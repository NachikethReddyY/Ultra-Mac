import AppKit
import Foundation
import Testing
@testable import UltraMacCore

// MARK: - Time

struct NowPlayingTimelineTests {
    private let t0 = Date(timeIntervalSince1970: 1_000)

    @Test func movesOnAtTheRate() {
        let elapsed = NowPlayingTimeline.elapsed(base: 30, at: t0, rate: 1, duration: 200, now: t0.addingTimeInterval(5))
        #expect(elapsed == 35)
        let double = NowPlayingTimeline.elapsed(base: 30, at: t0, rate: 2, duration: 200, now: t0.addingTimeInterval(5))
        #expect(double == 40)
    }

    @Test func staysPutWhilePaused() {
        let info = NowPlayingInfo(title: "A", duration: 200, elapsedAtTimestamp: 42, timestamp: t0, isPlaying: false, bundleID: "x")
        #expect(info.elapsed(at: t0.addingTimeInterval(60)) == 42)
    }

    @Test func neverPassesTheEndOrGoesBelowZero() {
        #expect(NowPlayingTimeline.elapsed(base: 190, at: t0, rate: 1, duration: 200, now: t0.addingTimeInterval(50)) == 200)
        #expect(NowPlayingTimeline.elapsed(base: 10, at: t0, rate: 1, duration: nil, now: t0.addingTimeInterval(50)) == 60)
        // A clock that reads earlier than the timestamp does not run backwards.
        #expect(NowPlayingTimeline.elapsed(base: 10, at: t0, rate: 1, duration: 200, now: t0.addingTimeInterval(-5)) == 10)
    }

    @Test func fractionNeedsALength() {
        #expect(NowPlayingTimeline.fraction(elapsed: 50, duration: 200) == 0.25)
        #expect(NowPlayingTimeline.fraction(elapsed: 50, duration: nil) == nil)
        #expect(NowPlayingTimeline.fraction(elapsed: 50, duration: 0) == nil)
        #expect(NowPlayingTimeline.fraction(elapsed: 500, duration: 200) == 1)
    }

    @Test func formatsClocks() {
        #expect(NowPlayingTimeFormat.clock(0) == "0:00")
        #expect(NowPlayingTimeFormat.clock(187.9) == "3:07")
        #expect(NowPlayingTimeFormat.clock(3729) == "1:02:09")
        #expect(NowPlayingTimeFormat.clock(-4) == "0:00")
        #expect(NowPlayingTimeFormat.clock(.nan) == "0:00")
        #expect(NowPlayingTimeFormat.remaining(elapsed: 100.2, duration: 200) == "-1:40")
        #expect(NowPlayingTimeFormat.remaining(elapsed: 250, duration: 200) == "-0:00")
    }

    @Test func commandsUseTheAdapterIDs() {
        #expect(NowPlayingCommand.play.mediaRemoteID == 0)
        #expect(NowPlayingCommand.pause.mediaRemoteID == 1)
        #expect(NowPlayingCommand.togglePlayPause.mediaRemoteID == 2)
        #expect(NowPlayingCommand.next.mediaRemoteID == 4)
        #expect(NowPlayingCommand.previous.mediaRemoteID == 5)
    }
}

// MARK: - Adapter JSON

struct MediaRemoteStreamDecoderTests {
    private let now = Date(timeIntervalSince1970: 5_000)

    private func line(diff: Bool, _ payload: String) -> Data {
        Data("{\"type\":\"data\",\"diff\":\(diff),\"payload\":\(payload)}".utf8)
    }

    private func info(_ event: MediaRemoteStreamDecoder.Event) -> NowPlayingInfo? {
        if case .info(let info) = event { return info }
        return nil
    }

    private let full = """
    {"title":"Song","artist":"Band","album":"Record","bundleIdentifier":"com.spotify.client","playing":true,\
    "playbackRate":1,"durationMicros":200000000,"elapsedTimeMicros":30500000,"timestampEpochMicros":1700000000000000}
    """

    @Test func readsAFullPayload() throws {
        var decoder = MediaRemoteStreamDecoder()
        let info = try #require(info(decoder.ingest(line(diff: false, full), now: now)))
        #expect(info.title == "Song")
        #expect(info.artist == "Band")
        #expect(info.album == "Record")
        #expect(info.bundleID == "com.spotify.client")
        #expect(info.isPlaying)
        #expect(info.playbackRate == 1)
        #expect(info.duration == 200)
        #expect(info.elapsedAtTimestamp == 30.5)
        #expect(info.timestamp == Date(timeIntervalSince1970: 1_700_000_000))
    }

    @Test func mergesDiffsIntoTheLastState() throws {
        var decoder = MediaRemoteStreamDecoder()
        _ = decoder.ingest(line(diff: false, full), now: now)
        let paused = try #require(info(decoder.ingest(line(diff: true, #"{"playing":false,"playbackRate":0,"elapsedTimeMicros":61000000}"#), now: now)))
        #expect(paused.title == "Song")
        #expect(!paused.isPlaying)
        #expect(paused.playbackRate == 0)
        #expect(paused.elapsedAtTimestamp == 61)
    }

    @Test func nullInADiffRemovesTheKey() throws {
        var decoder = MediaRemoteStreamDecoder()
        _ = decoder.ingest(line(diff: false, full), now: now)
        let result = try #require(info(decoder.ingest(line(diff: true, #"{"album":null}"#), now: now)))
        #expect(result.album == "")
        #expect(result.title == "Song")
    }

    @Test func aFullPayloadReplacesEverything() throws {
        var decoder = MediaRemoteStreamDecoder()
        _ = decoder.ingest(line(diff: false, full), now: now)
        let next = try #require(info(decoder.ingest(line(diff: false, #"{"title":"Other","bundleIdentifier":"com.apple.Music","playing":true}"#), now: now)))
        #expect(next.title == "Other")
        #expect(next.artist == "")
        #expect(next.duration == nil)
        #expect(next.timestamp == now)
    }

    @Test func anEmptyPayloadMeansNothingIsPlaying() {
        var decoder = MediaRemoteStreamDecoder()
        _ = decoder.ingest(line(diff: false, full), now: now)
        #expect(decoder.ingest(line(diff: false, "{}"), now: now) == .info(nil))
    }

    @Test func aBrowserIsShownAsTheBrowser() throws {
        var decoder = MediaRemoteStreamDecoder()
        let payload = #"{"title":"Video","bundleIdentifier":"com.apple.WebKit.GPU","parentApplicationBundleIdentifier":"com.apple.Safari","playing":true}"#
        let info = try #require(info(decoder.ingest(line(diff: false, payload), now: now)))
        #expect(info.bundleID == "com.apple.Safari")
    }

    @Test func aTinyDurationIsUnknown() throws {
        var decoder = MediaRemoteStreamDecoder()
        let payload = #"{"title":"Tab","bundleIdentifier":"com.apple.Safari","playing":false,"durationMicros":40498}"#
        let info = try #require(info(decoder.ingest(line(diff: false, payload), now: now)))
        #expect(info.duration == nil)
    }

    @Test func playingFallsBackToTheRate() throws {
        var decoder = MediaRemoteStreamDecoder()
        let info = try #require(info(decoder.ingest(line(diff: false, #"{"title":"T","bundleIdentifier":"a","playbackRate":1.5}"#), now: now)))
        #expect(info.isPlaying)
        #expect(info.playbackRate == 1.5)
    }

    @Test func decodesArtwork() throws {
        var decoder = MediaRemoteStreamDecoder()
        let bytes = Data([1, 2, 3, 4, 5])
        let payload = "{\"title\":\"T\",\"bundleIdentifier\":\"a\",\"playing\":true,\"artworkData\":\"\(bytes.base64EncodedString())\"}"
        #expect(info(decoder.ingest(line(diff: false, payload), now: now))?.artworkData == bytes)
    }

    @Test func ignoresLinesItCannotUse() {
        var decoder = MediaRemoteStreamDecoder()
        #expect(decoder.ingest(Data("not json".utf8), now: now) == .ignored)
        #expect(decoder.ingest(Data(#"{"type":"error","payload":{}}"#.utf8), now: now) == .ignored)
        #expect(decoder.ingest(Data(#"{"type":"data"}"#.utf8), now: now) == .ignored)
        #expect(decoder.ingest(Data("[]".utf8), now: now) == .ignored)
    }

    @Test func aTitleIsRequired() {
        var decoder = MediaRemoteStreamDecoder()
        #expect(decoder.ingest(line(diff: false, #"{"bundleIdentifier":"a","playing":true}"#), now: now) == .info(nil))
        #expect(decoder.ingest(line(diff: false, #"{"title":"","bundleIdentifier":"a","playing":true}"#), now: now) == .info(nil))
    }

    @MainActor @Test func notificationSoundsStayOutOfTheWidgetAndPlayer() throws {
        let service = NowPlayingService(makePrimary: { nil }, makeFallback: { FakeBackend() })
        var decoder = MediaRemoteStreamDecoder()
        service.apply(info(decoder.ingest(line(diff: false, #"{"title":"(4) WhatsApp","bundleIdentifier":"com.apple.Safari","playing":true}"#))))
        #expect(!service.hasTrack)
        let short = #"{"title":"(4) WhatsApp","bundleIdentifier":"com.apple.WebKit.GPU","parentApplicationBundleIdentifier":"com.apple.Safari","durationMicros":40498,"playing":true}"#
        service.apply(info(decoder.ingest(line(diff: false, short))))
        #expect(!service.hasTrack)
        service.apply(info(decoder.ingest(line(diff: true, #"{"playing":false}"#))))
        #expect(!service.hasTrack)
        service.apply(info(decoder.ingest(line(diff: true, #"{"durationMicros":20000000,"playing":true}"#))))
        #expect(service.isPlaying)
        service.apply(info(decoder.ingest(line(diff: false, #"{"title":"Notification","artist":"Band","bundleIdentifier":"com.apple.Music","playing":true}"#))))
        #expect(service.hasTrack)
    }

    @Test func readsTheLiveAdapterShape() throws {
        // Captured from a real `stream --micros` run: an incomplete payload with a helper process.
        let payload = #"{"playbackRate":0,"timestampEpochMicros":1796948766607169,"album":"","elapsedTimeMicros":0,"bundleIdentifier":"com.apple.WebKit.GPU","parentApplicationBundleIdentifier":"com.apple.Safari","processIdentifier":73047,"title":"(4) WhatsApp","uniqueIdentifier":14987036,"artist":"","durationMicros":40498,"playing":false,"supportedCommands":[{"id":0,"name":"Play","enabled":true}]}"#
        var decoder = MediaRemoteStreamDecoder()
        let info = try #require(info(decoder.ingest(line(diff: false, payload), now: now)))
        #expect(info.title == "(4) WhatsApp")
        #expect(info.bundleID == "com.apple.Safari")
        #expect(!info.isPlaying)
    }
}

struct LineBufferTests {
    @Test func joinsPiecesIntoLines() {
        var buffer = LineBuffer()
        #expect(buffer.append(Data("abc".utf8)).isEmpty)
        #expect(buffer.append(Data("def\nxy".utf8)).map { String(decoding: $0, as: UTF8.self) } == ["abcdef"])
        #expect(buffer.append(Data("z\n\n1\n".utf8)).map { String(decoding: $0, as: UTF8.self) } == ["xyz", "1"])
    }

    @Test func keepsMultibyteTextWhole() {
        var buffer = LineBuffer()
        let bytes = Array("é\n".utf8)
        #expect(buffer.append(Data(bytes.prefix(1))).isEmpty)
        #expect(buffer.append(Data(bytes.dropFirst())).map { String(decoding: $0, as: UTF8.self) } == ["é"])
    }
}

// MARK: - Restart

struct NowPlayingRestartPolicyTests {
    @Test func backsOffWhileItKeepsDyingQuickly() {
        var policy = NowPlayingRestartPolicy()
        #expect(policy.processEnded(aliveFor: 0.2) == .restart(after: 1))
        #expect(policy.processEnded(aliveFor: 0.2) == .restart(after: 2))
        #expect(policy.processEnded(aliveFor: 0.2) == .restart(after: 4))
        #expect(policy.processEnded(aliveFor: 0.2) == .restart(after: 8))
    }

    @Test func givesUpAfterTooManyQuickDeaths() {
        var policy = NowPlayingRestartPolicy()
        for _ in 0..<4 { _ = policy.processEnded(aliveFor: 0.1) }
        #expect(policy.processEnded(aliveFor: 0.1) == .giveUp)
    }

    @Test func aHealthyRunForgivesThePast() {
        var policy = NowPlayingRestartPolicy()
        for _ in 0..<3 { _ = policy.processEnded(aliveFor: 0.1) }
        #expect(policy.processEnded(aliveFor: 60) == .restart(after: 1))
        #expect(policy.processEnded(aliveFor: 0.1) == .restart(after: 1))
    }

    @Test func delayIsCapped() {
        var policy = NowPlayingRestartPolicy(baseDelay: 10, maxDelay: 30, maxQuickFailures: 10)
        _ = policy.processEnded(aliveFor: 0)
        _ = policy.processEnded(aliveFor: 0)
        #expect(policy.processEnded(aliveFor: 0) == .restart(after: 30))
    }
}

struct MediaRemoteAdapterLocationTests {
    private func present(_ folders: [String]) -> (String) -> Bool {
        let files = Set(folders.flatMap { [$0 + "/mediaremote-adapter.pl", $0 + "/MediaRemoteAdapter.framework/MediaRemoteAdapter"] })
        return { files.contains($0) }
    }

    @Test func picksTheFirstCompleteFolder() {
        let folders = [URL(fileURLWithPath: "/a"), URL(fileURLWithPath: "/b")]
        let found = MediaRemoteAdapterLocation.locate(in: folders, fileExists: present(["/b"]))
        #expect(found?.script.path == "/b/mediaremote-adapter.pl")
        #expect(found?.framework.path == "/b/MediaRemoteAdapter.framework")
        #expect(MediaRemoteAdapterLocation.locate(in: folders, fileExists: present(["/a", "/b"]))?.script.path == "/a/mediaremote-adapter.pl")
    }

    @Test func needsBothParts() {
        let folder = URL(fileURLWithPath: "/a")
        #expect(MediaRemoteAdapterLocation.locate(in: [folder], fileExists: { $0 == "/a/mediaremote-adapter.pl" }) == nil)
        #expect(MediaRemoteAdapterLocation.locate(in: [folder], fileExists: { _ in false }) == nil)
    }

    @Test func searchesTheBundleThenAnOverrideThenTheRepository() {
        let folders = MediaRemoteAdapterLocation.defaultFolders(
            resources: URL(fileURLWithPath: "/App.app/Contents/Resources"),
            environment: ["FUNMAC_MEDIAREMOTE_ADAPTER_DIR": "/custom"],
            sourceFile: "/repo/Sources/UltraMacCore/Island/NowPlaying/Backend.swift"
        )
        #expect(folders.map(\.path) == [
            "/App.app/Contents/Resources/MediaRemoteAdapter", "/custom", "/repo/Resources/MediaRemoteAdapter",
        ])
    }

    @Test func theRepositoryCopyIsBuilt() {
        // Guards the vendored files: scripts/fetch-mediaremote-adapter.sh produces them.
        let folders = MediaRemoteAdapterLocation.defaultFolders(resources: nil, environment: [:])
        #expect(MediaRemoteAdapterLocation.locate(in: folders) != nil)
    }
}

// MARK: - AppleScript fallback

struct NowPlayingAppleScriptTests {
    private let now = Date(timeIntervalSince1970: 100)
    private let sep = String(NowPlayingAppleScript.separator)

    @Test func parsesMusic() throws {
        let reply = ["playing", "Song", "Band", "Record", "215.5", "12.25"].joined(separator: sep)
        let info = try #require(NowPlayingAppleScript.parse(reply, player: .music, now: now))
        #expect(info.title == "Song")
        #expect(info.artist == "Band")
        #expect(info.album == "Record")
        #expect(info.duration == 215.5)
        #expect(info.elapsedAtTimestamp == 12.25)
        #expect(info.isPlaying)
        #expect(info.bundleID == "com.apple.Music")
        #expect(info.timestamp == now)
    }

    @Test func spotifyDurationIsInMilliseconds() throws {
        let reply = ["paused", "Song", "Band", "Record", "215500", "3", "https://i.scdn.co/image/abc"].joined(separator: sep)
        let info = try #require(NowPlayingAppleScript.parse(reply, player: .spotify, now: now))
        #expect(info.duration == 215.5)
        #expect(!info.isPlaying)
        #expect(info.artworkURL?.absoluteString == "https://i.scdn.co/image/abc")
    }

    @Test func acceptsADecimalComma() throws {
        let reply = ["playing", "S", "A", "B", "215,5", "12,25"].joined(separator: sep)
        let info = try #require(NowPlayingAppleScript.parse(reply, player: .music, now: now))
        #expect(info.duration == 215.5)
        #expect(info.elapsedAtTimestamp == 12.25)
    }

    @Test func refusesWhatItCannotUse() {
        #expect(NowPlayingAppleScript.parse("", player: .music, now: now) == nil)
        #expect(NowPlayingAppleScript.parse("playing\(sep)Only", player: .music, now: now) == nil)
        let stopped = ["stopped", "Song", "A", "B", "1", "0"].joined(separator: sep)
        #expect(NowPlayingAppleScript.parse(stopped, player: .music, now: now) == nil)
        let untitled = ["playing", "", "A", "B", "100", "0"].joined(separator: sep)
        #expect(NowPlayingAppleScript.parse(untitled, player: .music, now: now) == nil)
    }

    @Test func onlyHttpsArtworkIsAccepted() throws {
        let reply = ["playing", "S", "A", "B", "100000", "0", "file:///etc/passwd"].joined(separator: sep)
        #expect(try #require(NowPlayingAppleScript.parse(reply, player: .spotify, now: now)).artworkURL == nil)
    }

    @Test func prefersWhatIsPlaying() {
        let paused = NowPlayingInfo(title: "P", timestamp: now, isPlaying: false, bundleID: "com.apple.Music")
        let playing = NowPlayingInfo(title: "Q", timestamp: now, isPlaying: true, bundleID: "com.spotify.client")
        #expect(NowPlayingAppleScript.choose([paused, playing])?.title == "Q")
        #expect(NowPlayingAppleScript.choose([paused])?.title == "P")
        #expect(NowPlayingAppleScript.choose([]) == nil)
    }

    @Test func buildsCommands() {
        #expect(NowPlayingAppleScript.commandSource(.togglePlayPause, app: "Music") == #"tell application "Music" to playpause"#)
        #expect(NowPlayingAppleScript.commandSource(.next, app: "Spotify") == #"tell application "Spotify" to next track"#)
        #expect(NowPlayingAppleScript.commandSource(.previous, app: "Spotify") == #"tell application "Spotify" to previous track"#)
        #expect(NowPlayingAppleScript.seekSource(to: 61.5, app: "Music") == #"tell application "Music" to set player position to 61.50"#)
        #expect(NowPlayingAppleScript.seekSource(to: -3, app: "Music").hasSuffix("0.00"))
    }

    @Test func pollScriptsCompileAndNameTheirApp() {
        for player in ScriptablePlayer.all {
            let source = NowPlayingAppleScript.pollSource(for: player)
            #expect(source.contains("tell application \"\(player.appName)\""))
            // Compiling does not run it, so no app is launched and no permission asked.
            #expect(NSAppleScript(source: source)?.compileAndReturnError(nil) == true)
        }
        #expect(NowPlayingAppleScript.pollSource(for: .spotify).contains("artwork url"))
        #expect(!NowPlayingAppleScript.pollSource(for: .music).contains("artwork url"))
    }
}

// MARK: - The activity

struct NowPlayingActivityPolicyTests {
    private let t0 = Date(timeIntervalSince1970: 1_000)
    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    @Test func showsWhilePlaying() {
        var policy = NowPlayingActivityPolicy()
        #expect(policy.update(hasTrack: true, isPlaying: true, now: t0) == .init(action: .show(expiresAt: nil), wakeAt: nil))
    }

    @Test func endsWithNoTrack() {
        var policy = NowPlayingActivityPolicy()
        #expect(policy.update(hasTrack: false, isPlaying: false, now: t0).action == .end)
    }

    @Test func staysThroughTheGraceThenFadesOut() {
        var policy = NowPlayingActivityPolicy()
        _ = policy.update(hasTrack: true, isPlaying: true, now: t0)
        // Paused at +5.
        #expect(policy.update(hasTrack: true, isPlaying: false, now: at(5)) == .init(action: .show(expiresAt: nil), wakeAt: at(15)))
        #expect(policy.update(hasTrack: true, isPlaying: false, now: at(14.9)).action == .show(expiresAt: nil))
        // Ten seconds on, it gets three more.
        #expect(policy.update(hasTrack: true, isPlaying: false, now: at(15)) == .init(action: .show(expiresAt: at(18)), wakeAt: at(18)))
        #expect(policy.update(hasTrack: true, isPlaying: false, now: at(18)).action == .end)
        // A pause report that arrives again later does not bring it back.
        #expect(policy.update(hasTrack: true, isPlaying: false, now: at(30)).action == .end)
    }

    @Test func playingAgainBringsItBack() {
        var policy = NowPlayingActivityPolicy()
        _ = policy.update(hasTrack: true, isPlaying: false, now: t0)
        #expect(policy.update(hasTrack: true, isPlaying: false, now: at(40)).action == .end)
        #expect(policy.update(hasTrack: true, isPlaying: true, now: at(41)).action == .show(expiresAt: nil))
        // The next pause starts a fresh grace period.
        #expect(policy.update(hasTrack: true, isPlaying: false, now: at(50)).action == .show(expiresAt: nil))
    }
}

struct EqualiserBarsTests {
    @Test func staysStillWhilePaused() {
        #expect(EqualiserBars.heights(at: 0, playing: false) == EqualiserBars.heights(at: 123.4, playing: false))
        #expect(EqualiserBars.heights(at: 0, playing: false).count == 4)
    }

    @Test func movesWhilePlayingAndStaysInRange() {
        var seen = Set<Double>()
        for step in 0..<400 {
            let heights = EqualiserBars.heights(at: Double(step) * 0.05, playing: true)
            #expect(heights.count == 4)
            for height in heights {
                #expect(height >= 0.2 && height <= 1)
                seen.insert(height)
            }
        }
        #expect(seen.count > 50)
    }

    @Test func barsDoNotMoveInStep() {
        let heights = EqualiserBars.heights(at: 3.3, playing: true)
        #expect(Set(heights).count == 4)
    }
}

// MARK: - The service

@MainActor
private final class FakeBackend: NowPlayingBackend {
    var onUpdate: (@MainActor (NowPlayingInfo?) -> Void)?
    var onFailure: (@MainActor () -> Void)?
    var started = false
    var stopped = false
    var sent: [NowPlayingCommand] = []
    var seeks: [TimeInterval] = []

    func start() { started = true }
    func stop() { stopped = true }
    func send(_ command: NowPlayingCommand) { sent.append(command) }
    func seek(to seconds: TimeInterval) { seeks.append(seconds) }
}

@MainActor
struct NowPlayingServiceTests {
    private let t0 = Date(timeIntervalSince1970: 1_000)

    private func make(primary: FakeBackend?, fallback: FakeBackend = FakeBackend(), clock: @escaping () -> Date = { Date(timeIntervalSince1970: 1_000) }) -> NowPlayingService {
        NowPlayingService(makePrimary: { primary }, makeFallback: { fallback }, clock: clock)
    }

    private func song(_ title: String = "Song", playing: Bool = true, artwork: Data? = nil, elapsed: TimeInterval = 10) -> NowPlayingInfo {
        NowPlayingInfo(title: title, artist: "Band", duration: 200, elapsedAtTimestamp: elapsed, timestamp: Date(timeIntervalSince1970: 1_000), isPlaying: playing, bundleID: "com.apple.Music", artworkData: artwork)
    }

    private func png() throws -> Data {
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        return try #require(rep.representation(using: .png, properties: [:]))
    }

    @Test func usesTheAdapterWhenThereIsOne() {
        let primary = FakeBackend()
        let fallback = FakeBackend()
        let service = make(primary: primary, fallback: fallback)
        service.start()
        #expect(primary.started)
        #expect(!fallback.started)
        #expect(service.backendName == "mediaremote-adapter")
    }

    @Test func fallsBackToAppleScriptWithoutTheAdapter() {
        let fallback = FakeBackend()
        let service = make(primary: nil, fallback: fallback)
        service.start()
        #expect(fallback.started)
        #expect(service.backendName == "applescript")
    }

    @Test func fallsBackWhenTheAdapterGivesUp() {
        let primary = FakeBackend()
        let fallback = FakeBackend()
        let service = make(primary: primary, fallback: fallback)
        service.start()
        primary.onFailure?()
        #expect(primary.stopped)
        #expect(fallback.started)
        #expect(service.backendName == "applescript")
    }

    @Test func publishesUpdatesAndTellsTheListener() {
        let backend = FakeBackend()
        let service = make(primary: backend)
        var calls = 0
        service.didUpdate = { calls += 1 }
        service.start()
        backend.onUpdate?(song())
        #expect(service.title == "Song")
        #expect(service.artist == "Band")
        #expect(service.duration == 200)
        #expect(service.isPlaying)
        #expect(service.hasTrack)
        #expect(service.sourceBundleID == "com.apple.Music")
        #expect(calls == 1)
        // The same report again changes nothing.
        backend.onUpdate?(song())
        #expect(calls == 1)
        backend.onUpdate?(nil)
        #expect(!service.hasTrack)
        #expect(calls == 2)
    }

    @Test func extrapolatesTheElapsedTime() {
        let backend = FakeBackend()
        let service = make(primary: backend)
        service.start()
        backend.onUpdate?(song(elapsed: 10))
        #expect(service.elapsed(at: t0.addingTimeInterval(7)) == 17)
        backend.onUpdate?(song(playing: false, elapsed: 10))
        #expect(service.elapsed(at: t0.addingTimeInterval(7)) == 10)
    }

    @Test func togglingShowsAtOnceAndSendsTheCommand() {
        let backend = FakeBackend()
        let later = t0.addingTimeInterval(4)
        let service = make(primary: backend, clock: { later })
        service.start()
        backend.onUpdate?(song(elapsed: 10))
        service.togglePlayPause()
        #expect(!service.isPlaying)
        #expect(service.elapsedAtTimestamp == 14)
        #expect(backend.sent.count == 1)
        service.togglePlayPause()
        #expect(service.isPlaying)
        #expect(service.playbackRate == 1)
        #expect(backend.sent.count == 2)
    }

    @Test func nextAndPreviousGoToTheBackend() {
        let backend = FakeBackend()
        let service = make(primary: backend)
        service.start()
        service.next()
        service.previous()
        #expect(backend.sent.map(\.mediaRemoteID) == [4, 5])
    }

    @Test func seekingMovesAtOnceAndStaysInsideTheTrack() {
        let backend = FakeBackend()
        let service = make(primary: backend)
        service.start()
        backend.onUpdate?(song())
        service.seek(to: 90)
        #expect(service.elapsedAtTimestamp == 90)
        service.seek(to: 9_999)
        #expect(service.elapsedAtTimestamp == 200)
        service.seek(to: -5)
        #expect(service.elapsedAtTimestamp == 0)
        #expect(backend.seeks == [90, 200, 0])
    }

    @Test func seekingWithNothingPlayingDoesNothing() {
        let backend = FakeBackend()
        let service = make(primary: backend)
        service.start()
        service.seek(to: 10)
        service.togglePlayPause()
        #expect(backend.seeks.isEmpty)
        #expect(!service.hasTrack)
    }

    @Test func keepsArtworkForTheSameSongAndDropsItForANewOne() throws {
        let backend = FakeBackend()
        let service = make(primary: backend)
        service.start()
        let data = try png()
        backend.onUpdate?(song(artwork: data))
        #expect(service.artwork != nil)
        // Artwork often vanishes for a moment; the song is the same, so keep it.
        backend.onUpdate?(song(artwork: nil, elapsed: 20))
        #expect(service.artwork != nil)
        backend.onUpdate?(song("Another", artwork: nil))
        #expect(service.artwork == nil)
    }

    @Test func badArtworkBytesAreIgnored() {
        let backend = FakeBackend()
        let service = make(primary: backend)
        service.start()
        backend.onUpdate?(song(artwork: Data([1, 2, 3])))
        #expect(service.artwork == nil)
        #expect(service.hasTrack)
    }

    @Test func stopClearsEverythingAndStopsTheBackend() {
        let backend = FakeBackend()
        let service = make(primary: backend)
        service.start()
        backend.onUpdate?(song())
        service.stop()
        #expect(backend.stopped)
        #expect(!service.hasTrack)
        #expect(service.backendName == "none")
    }
}

struct NowPlayingLaunchTests {
    @Test func testATrackAlreadyPausedAtLaunchIsNotShown() {
        var policy = NowPlayingActivityPolicy()
        let t0 = Date(timeIntervalSince1970: 1000)
        #expect(policy.update(hasTrack: true, isPlaying: false, now: t0).action == .end)
        #expect(policy.update(hasTrack: true, isPlaying: true, now: t0.addingTimeInterval(1)).action == .show(expiresAt: nil))
    }
}

// MARK: - Artwork tint

struct NowPlayingTintTests {
    @Test func darkColoursAreBrightenedKeepingTheirHue() {
        let dark = NowPlayingTint.RGB(red: 0.3, green: 0.05, blue: 0.05)
        let result = NowPlayingTint.vivid(dark)
        #expect(NowPlayingTint.hsb(of: result).brightness >= NowPlayingTint.minimumBrightness - 0.0001)
        #expect(abs(NowPlayingTint.hsb(of: result).hue - NowPlayingTint.hsb(of: dark).hue) < 0.01)
        #expect(result.red > result.green)
    }

    @Test func brightColoursAreLeftAlone() {
        let bright = NowPlayingTint.RGB(red: 0.2, green: 0.9, blue: 0.4)
        let result = NowPlayingTint.vivid(bright)
        #expect(abs(result.red - bright.red) < 0.001)
        #expect(abs(result.green - bright.green) < 0.001)
        #expect(abs(result.blue - bright.blue) < 0.001)
    }

    @Test func blackBecomesALightGrey() {
        let result = NowPlayingTint.vivid(.init(red: 0, green: 0, blue: 0))
        #expect(result.red == result.green && result.green == result.blue)
        #expect(result.red >= NowPlayingTint.minimumBrightness - 0.0001)
    }

    @Test func averagesPremultipliedPixelsAndIgnoresTransparent() {
        // One opaque red pixel and one fully transparent pixel.
        let mean = NowPlayingTint.average(premultipliedRGBA: [255, 0, 0, 255, 0, 0, 0, 0])
        #expect(mean == .init(red: 1, green: 0, blue: 0))
        #expect(NowPlayingTint.average(premultipliedRGBA: [0, 0, 0, 0]) == nil)
    }

    @Test func averagesASolidImage() {
        let image = NSImage(size: NSSize(width: 40, height: 40), flipped: false) { rect in
            NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1).setFill()
            rect.fill()
            return true
        }
        let mean = NowPlayingTint.average(of: image)
        #expect(mean != nil)
        #expect((mean?.blue ?? 0) > 0.9)
        #expect((mean?.red ?? 1) < 0.1)
        #expect(NowPlayingTint.tint(for: nil) == nil)
    }
}
