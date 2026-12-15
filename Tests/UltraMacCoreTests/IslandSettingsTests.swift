import Foundation
import SwiftUI
import Testing
@testable import UltraMacCore

struct IslandSettingsTests {
    private func decode(_ json: String) throws -> IslandSettings {
        try JSONDecoder().decode(IslandSettings.self, from: Data(json.utf8))
    }

    @Test func testEmptyObjectDecodesToDefaults() throws {
        let settings = try decode("{}")
        #expect(settings == IslandSettings())
        #expect(settings.openOnHover)
        #expect(settings.hoverDelay == 0.15)
        #expect(settings.openOnClick)
        #expect(settings.hapticOnOpen)
        #expect(settings.openOnSwipe)
        #expect(settings.openOnDrag)
        #expect(settings.dynamicGlass)
        #expect(settings.showsNowPlaying)
        #expect(settings.replacesSystemHUD)
        #expect(settings.showsShelf)
        #expect(settings.showsCalendar)
        #expect(settings.showsTimers)
        #expect(settings.showsBattery)
    }

    @Test func hapticPreferenceSurvivesRelaunch() throws {
        var settings = IslandSettings()
        settings.hapticOnOpen = false
        let saved = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(IslandSettings.self, from: saved).hapticOnOpen == false)
    }

    @Test func testOnlyOpenOnHoverKeepsEveryOtherDefault() throws {
        let settings = try decode(#"{"openOnHover": false}"#)
        var expected = IslandSettings()
        expected.openOnHover = false
        #expect(settings == expected)
        #expect(!settings.openOnHover)
        #expect(settings.hoverDelay == 0.15)
        #expect(settings.showsBattery)
    }

    @Test func testUnknownKeysAreIgnored() throws {
        let settings = try decode(#"{"someFutureSetting": 3, "showsShelf": false}"#)
        var expected = IslandSettings()
        expected.showsShelf = false
        #expect(settings == expected)
    }

    @Test func testWrongTypeFallsBackToTheDefaultForThatKey() throws {
        let settings = try decode(#"{"hoverDelay": "slow", "openOnClick": false}"#)
        #expect(settings.hoverDelay == 0.15)
        #expect(!settings.openOnClick)
    }

    @Test func testEveryValueSurvivesAnEncodeDecodeRoundTrip() throws {
        var settings = IslandSettings()
        settings.openOnHover = false
        settings.hoverDelay = 0.4
        settings.openOnClick = false
        settings.openOnSwipe = false
        settings.openOnDrag = false
        settings.dynamicGlass = false
        settings.showsNowPlaying = false
        settings.replacesSystemHUD = false
        settings.showsShelf = false
        settings.showsCalendar = false
        settings.showsTimers = false
        settings.showsBattery = false

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(IslandSettings.self, from: data)
        #expect(decoded == settings)
    }
}

@MainActor
struct IslandSettingsStoreTests {
    /// A UserDefaults suite that exists only for one test.
    private func makeDefaults() -> (defaults: UserDefaults, name: String) {
        let name = "IslandSettingsStoreTests-\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    @Test func hoverStartsFeedbackOnceAndOpeningCompletesIt() async throws {
        var patterns: [NSHapticFeedbackManager.FeedbackPattern] = []
        let haptics = IslandHaptics { patterns.append($0) }
        haptics.entered()
        haptics.entered()
        #expect(patterns == [.alignment])
        haptics.opened()
        try await Task.sleep(for: .milliseconds(180))
        #expect(patterns == [.alignment, .generic])
    }

    @Test func cancellingAnImmediateOpenSuppressesTheSecondTap() async throws {
        var patterns: [NSHapticFeedbackManager.FeedbackPattern] = []
        let haptics = IslandHaptics { patterns.append($0) }
        haptics.opened()
        haptics.cancel()
        try await Task.sleep(for: .milliseconds(150))
        #expect(patterns == [.alignment])
    }

    @Test func openingRequestsFeedbackOnceAndChangingTabsDoesNotPulse() {
        let (defaults, name) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = IslandSettingsStore(defaults: defaults)
        let geometry = IslandGeometry(screenFrame: .zero, notchSize: .zero, hasNotch: true)
        let model = IslandModel(center: IslandCenter(), settings: settings, geometry: geometry, defaults: defaults)
        var pulses = 0
        model.open(tab: nil) { pulses += 1 }
        model.open(tab: IslandTabID.apps) { pulses += 1 }
        #expect(pulses == 1)
        model.close()
        settings.value.hapticOnOpen = false
        model.open(tab: nil) { pulses += 1 }
        #expect(pulses == 1)
    }

    @Test func testStartsWithDefaultsWhenNothingIsSaved() {
        let (defaults, name) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = IslandSettingsStore(defaults: defaults)
        #expect(store.value == IslandSettings())
    }

    @Test func testChangesRoundTripThroughDefaults() {
        let (defaults, name) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = IslandSettingsStore(defaults: defaults)
        store.value.openOnHover = false
        store.value.hoverDelay = 0.6

        let reopened = IslandSettingsStore(defaults: defaults)
        #expect(reopened.value == store.value)
        #expect(!reopened.value.openOnHover)
        #expect(reopened.value.hoverDelay == 0.6)
    }

    @Test func testSavedDataIsStoredUnderTheDocumentedKey() throws {
        let (defaults, name) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = IslandSettingsStore(defaults: defaults)
        store.value.showsCalendar = false

        let data = try #require(defaults.data(forKey: IslandSettingsStore.key))
        let decoded = try JSONDecoder().decode(IslandSettings.self, from: data)
        #expect(decoded.showsCalendar == false)
    }

    @Test func testCorruptDataFallsBackToDefaults() {
        let (defaults, name) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(Data("not json".utf8), forKey: IslandSettingsStore.key)
        let store = IslandSettingsStore(defaults: defaults)
        #expect(store.value == IslandSettings())
    }

    @Test func testOnChangeFiresOnlyWhenTheValueActuallyChanges() {
        let (defaults, name) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = IslandSettingsStore(defaults: defaults)
        var calls: [(IslandSettings, IslandSettings)] = []
        store.onChange = { old, new in calls.append((old, new)) }

        store.value = IslandSettings()
        #expect(calls.isEmpty)

        store.value.openOnDrag = false
        #expect(calls.count == 1)
        #expect(calls.first?.0.openOnDrag == true)
        #expect(calls.first?.1.openOnDrag == false)
    }
}

@MainActor
struct IslandModuleCatalogTests {
    @Test func testIslandEntryExists() throws {
        let entry = try #require(ModuleCatalog.entry(id: "island"))
        #expect(entry.id == ModuleCatalog.islandID)
        #expect(entry.name == "Dynamic Island")
        #expect(entry.symbol == "capsule.tophalf.filled")
        #expect(entry.category == .fun)
        #expect(!entry.enabledByDefault)
        #expect(ModuleCatalog.all.contains { $0.id == "island" })
    }

    @Test func testIslandEntryBuildsAnIslandModule() throws {
        let entry = try #require(ModuleCatalog.entry(id: "island"))
        let module = try #require(entry.makeModule() as? IslandModule)
        #expect(module.id == "island")
        #expect(module.name == "Dynamic Island")
        #expect(module.category == entry.category)
    }
}
