import Foundation
import Testing
@testable import UltraMacCore

/// The pure parts of how Dictation, Optimiser, Screenshot, Clipboard and Cleaner publish to the island.
@MainActor
struct IslandIntegrationTests {
    // MARK: dictation

    @Test func dictationShowsOnlyWhenNotchIsChosenAndIslandIsRunning() {
        func stage(_ phase: DictationPhase, _ placement: IndicatorPlacement, running: Bool = true, revealed: Bool = true, editing: Bool = false) -> DictationIslandStage {
            DictationIslandRouting.stage(phase: phase, isRevealed: revealed, isEditing: editing, placement: placement, islandRunning: running)
        }
        #expect(stage(.recording, .notch) == .recording(editing: false))
        #expect(stage(.recording, .notch, editing: true) == .recording(editing: true))
        #expect(stage(.recording, .notch, revealed: false) == .none)
        #expect(stage(.transcribing, .notch) == .working)
        #expect(stage(.polishing, .notch) == .working)
        #expect(stage(.done, .notch) == .done)
        #expect(stage(.idle, .notch) == .none)
        #expect(stage(.message("Hi"), .notch) == .none)
        #expect(stage(.recording, .followDisplay) == .none)
        #expect(stage(.recording, .notch, running: false) == .none)
    }

    @Test func recorderStaysHiddenOnlyWhileTheIslandShowsIt() {
        func hidden(_ phase: DictationPhase, _ placement: IndicatorPlacement = .notch, running: Bool = true, armed: Bool = false) -> Bool {
            DictationIslandRouting.hudHidden(phase: phase, placement: placement, islandRunning: running, cancelArmed: armed)
        }
        #expect(hidden(.recording))
        #expect(hidden(.transcribing))
        #expect(hidden(.done))
        // The Escape-again question needs the recorder.
        #expect(!hidden(.recording, armed: true))
        // Notices and the recovery card have no island form.
        #expect(!hidden(.message("Nothing heard")))
        #expect(!hidden(.recovery(text: "x", reason: "y")))
        // The island is off, or another placement is chosen: the recorder works as before.
        #expect(!hidden(.recording, running: false))
        #expect(!hidden(.recording, .followDisplay))
        #expect(!hidden(.recording, .fixed))
    }

    @Test func notchFallsBackToTheDefaultPlacement() {
        #expect(IndicatorPlacement.notch.recorderPlacement == .followDisplay)
        #expect(IndicatorPlacement.fixed.recorderPlacement == .fixed)
        #expect(IndicatorPlacement.followPointer.recorderPlacement == .followPointer)
        #expect(IndicatorPlacement.allCases.contains(.notch))
        #expect(IndicatorPlacement.notch.title == "In the notch")
    }

    @Test func savedIndicatorSettingsStillDecode() throws {
        func indicator(_ json: String) throws -> IndicatorPlacement {
            try JSONDecoder().decode(DictationSettings.self, from: Data(json.utf8)).indicator
        }
        #expect(try indicator(#"{"indicator":"fixed"}"#) == .fixed)
        #expect(try indicator(#"{"indicator":"followPointer"}"#) == .followPointer)
        #expect(try indicator(#"{"indicator":"notch"}"#) == .notch)
        // Missing or unknown values keep the default instead of wiping the other settings.
        #expect(try indicator(#"{}"#) == .followDisplay)
        #expect(try indicator(#"{"indicator":"somewhereElse"}"#) == .followDisplay)

        var settings = DictationSettings()
        settings.indicator = .notch
        let round = try JSONDecoder().decode(DictationSettings.self, from: JSONEncoder().encode(settings))
        #expect(round.indicator == .notch)
    }

    @Test func meterShowsTheNewestLevelsClamped() {
        #expect(DictationIslandRouting.meterLevels([0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 2.0]) == [0.3, 0.4, 0.5, 0.6, 1.0])
        #expect(DictationIslandRouting.meterLevels([0.5, -1]) == [0, 0, 0, 0.5, 0])
        #expect(DictationIslandRouting.meterLevels([]) == [0, 0, 0, 0, 0])
    }

    // MARK: optimiser

    @Test func waveTracksFilesThatArriveWhileOthersRun() {
        var wave = OptimiserWave()
        let start = Date(timeIntervalSince1970: 100)
        #expect(wave.update(pending: 4, at: start) == nil)
        #expect(wave.total == 4 && wave.done == 0 && wave.isWorthShowing)
        #expect(wave.update(pending: 3, at: start) == nil)
        #expect(wave.done == 1)
        // Two more arrive: the burst grows, the finished ones stay counted.
        #expect(wave.update(pending: 5, at: start) == nil)
        #expect(wave.total == 6 && wave.done == 1)
        let ended = wave.update(pending: 0, at: start)
        #expect(ended == OptimiserWave.Ended(files: 6, startedAt: start))
        #expect(!wave.isActive)
    }

    @Test func smallBurstsAreNotWorthShowing() {
        var wave = OptimiserWave()
        let start = Date(timeIntervalSince1970: 100)
        _ = wave.update(pending: 1, at: start)
        #expect(!wave.isWorthShowing)
        let ended = wave.update(pending: 0, at: start)
        #expect(ended?.isWorthShowing == false)
        // Quiet queues end nothing.
        #expect(wave.update(pending: 0, at: start) == nil)
    }

    // MARK: shared formatting

    @Test func byteAndProgressText() {
        #expect(IslandBridge.fraction(done: 12, total: 40) == "12/40")
        #expect(IslandBridge.fraction(done: -1, total: 3) == "0/3")
        #expect(IslandBridge.progress(done: 10, total: 40) == 0.25)
        #expect(IslandBridge.progress(done: 5, total: 0) == 0)
        #expect(IslandBridge.progress(done: 9, total: 3) == 1)
        #expect(IslandBridge.bytes(120_000_000).hasPrefix("120"))
        #expect(IslandBridge.bytes(-5) == IslandBridge.bytes(0))
    }

    // MARK: screenshot and cleaner

    @Test func screenshotNoticeSaysWhatHappened() {
        #expect(ScreenshotIsland.label(saved: true) == "Saved")
        #expect(ScreenshotIsland.label(saved: false) == "Copied")
    }

    @Test func cleanerNoticeNeedsSomethingFreed() {
        #expect(CleanerIsland.text(freedBytes: 0) == nil)
        #expect(CleanerIsland.text(freedBytes: -1) == nil)
        let text = CleanerIsland.text(freedBytes: 2_300_000_000)
        #expect(text?.hasPrefix("Freed 2") == true)
        #expect(text?.hasSuffix("GB") == true)
    }

    @Test func cleanerAndScreenshotPostNothingWhileTheIslandIsOff() {
        let center = IslandCenter()
        let report = DeletionReport(mode: .trash, dryRun: false)
        CleanerIsland.announce(report, center: center)
        #expect(center.activities.isEmpty)
    }

    @Test func cleanerPostsANoticeWhileTheIslandIsOn() {
        let center = IslandCenter()
        center.isRunning = true
        let record = DeletionRecord(id: UUID(), originalPath: "/tmp/a", trashedPath: nil, bytes: 5_000_000)
        CleanerIsland.announce(DeletionReport(mode: .trash, dryRun: false, removed: [record]), center: center)
        #expect(center.activities[CleanerIsland.activityID]?.kind == .notice)
        // A dry run frees nothing.
        center.end(CleanerIsland.activityID)
        CleanerIsland.announce(DeletionReport(mode: .trash, dryRun: true, removed: [record]), center: center)
        #expect(center.activities.isEmpty)
    }

    // MARK: clipboard

    private func store() throws -> ClipboardStore {
        try ClipboardStore(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("island-clipboard-\(UUID().uuidString)", isDirectory: true))
    }

    @Test func clipboardTabIsRegisteredWithItsFixedDetails() throws {
        let store = try store()
        let model = ClipboardIslandModel(store: store, paster: ClipboardPaster(imageStore: store.images), center: IslandCenter())
        let tab = ClipboardIslandModel.tab(model: model)
        #expect(tab.id == IslandTabID.clipboard)
        #expect(tab.title == "Clipboard")
        #expect(tab.symbol == "doc.on.clipboard")
        #expect(tab.order == 4)
        #expect(!tab.needsKeyboard)
    }

    @Test func clipboardTabListsTheLatestTwelveAndCopiesBackWithoutPasting() throws {
        let store = try store()
        let start = Date(timeIntervalSince1970: 1_000_000)
        for index in 0..<15 {
            let at = start.addingTimeInterval(Double(index))
            _ = try store.add(ClipboardItem(
                payload: .text("item \(index)"), sourceAppBundleID: nil, sourceAppName: nil, createdAt: at, lastUsedAt: at
            ), now: at)
        }
        var written: [[(type: String, data: Data)]] = []
        var keys = 0
        let paster = ClipboardPaster(
            imageStore: store.images,
            writer: { written.append($0) },
            trusted: { true },
            requestTrust: {},
            postKey: { _, _ in keys += 1 }
        )
        let center = IslandCenter()
        var closed = 0
        center.closeHandler = { closed += 1 }
        let model = ClipboardIslandModel(store: store, paster: paster, center: center)

        #expect(model.items.count == ClipboardIslandModel.itemLimit)
        #expect(model.items.first?.searchText.hasPrefix("item 14") == true)

        model.choose(model.items[2])
        #expect(written.count == 1)
        #expect(written[0].contains { $0.type == PasteboardType.string && String(data: $0.data, encoding: .utf8) == "item 12" })
        // Copied back only: no Command-V even though Accessibility is allowed.
        #expect(keys == 0)
        #expect(closed == 1)
    }
}
