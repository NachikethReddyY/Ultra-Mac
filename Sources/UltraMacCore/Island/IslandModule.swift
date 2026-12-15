import AppKit
import Observation
import SwiftUI

/// The Dynamic Island: a surface around the notch that other features show
/// live activities and tabs on. See `IslandCenter`.
@MainActor
@Observable
final class IslandModule: FunModule {
    let id = ModuleCatalog.islandID
    let name = "Dynamic Island"
    let symbol = "capsule.tophalf.filled"
    var summary: String { ModuleCatalog.island.summary }
    var category: ModuleCategory { .fun }

    let settings: IslandSettingsStore
    @ObservationIgnored private let center: IslandCenter
    @ObservationIgnored private var controller: IslandController?
    @ObservationIgnored private let features: [any IslandFeature]
    @ObservationIgnored private var running: Set<ObjectIdentifier> = []

    init(center: IslandCenter = .shared, defaults: UserDefaults = .standard, features: [any IslandFeature]? = nil) {
        self.center = center
        self.settings = IslandSettingsStore(defaults: defaults)
        self.features = features ?? IslandFeatures.make()
    }

    var actions: [FunAction] {
        [FunAction(id: "island.toggle", title: "Open or Close the Island", symbol: symbol) { [weak self] _ in
            self?.controller?.toggle()
        }]
    }

    var settingsView: AnyView? { AnyView(IslandSettingsView(settings: settings)) }

    func start(context: ActionContext) {
        guard controller == nil else { return }
        center.isRunning = true
        let controller = IslandController(center: center, settings: settings)
        self.controller = controller
        controller.start()
        let center = center
        let settings = settings
        center.register(IslandTab(id: IslandTabID.apps, title: "Apps", symbol: "square.grid.2x2.fill", order: 1000) {
            IslandAppsView(center: center)
        })
        center.register(IslandTab(id: IslandTabID.customise, title: "Customise", symbol: "paintbrush.fill", order: 1001, tint: IslandStyle.purple) {
            IslandCustomiseView(center: center, settings: settings)
        })
        center.order = settings.value.activityOrder
        settings.onChange = { [weak self] _, _ in
            guard let self else { return }
            self.center.order = self.settings.value.activityOrder
            self.controller?.applySettings()
            self.syncFeatures()
        }
        syncFeatures()
    }

    func stop() {
        settings.onChange = nil
        for feature in features where running.contains(ObjectIdentifier(feature)) { feature.stop() }
        running = []
        controller?.stop()
        controller = nil
        center.unregister(tab: IslandTabID.apps)
        center.unregister(tab: IslandTabID.customise)
        center.isRunning = false
    }

    /// Starts features the user turned on and stops the ones turned off.
    private func syncFeatures() {
        let value = settings.value
        for feature in features {
            let key = ObjectIdentifier(feature)
            let wanted = feature.isEnabled(in: value)
            if wanted, !running.contains(key) {
                feature.start(center: center)
                running.insert(key)
            } else if !wanted, running.contains(key) {
                feature.stop()
                running.remove(key)
            }
        }
    }
}

private struct IslandSettingsView: View {
    @Bindable var settings: IslandSettingsStore

    var body: some View {
        Section {
            Toggle("Hover over the notch", isOn: $settings.value.openOnHover)
            if settings.value.openOnHover {
                LabeledContent("Hover delay") {
                    Slider(value: $settings.value.hoverDelay, in: 0...0.6, step: 0.05)
                        .frame(width: 160)
                    Text("\(Int(settings.value.hoverDelay * 1000)) ms")
                        .monospacedDigit()
                        .frame(width: 56, alignment: .trailing)
                }
            }
            Toggle("Click the notch", isOn: $settings.value.openOnClick)
            Toggle("Swipe down on the notch", isOn: $settings.value.openOnSwipe)
            Toggle("Drag a file to the notch", isOn: $settings.value.openOnDrag)
            Toggle("Trackpad feedback when opening", isOn: $settings.value.hapticOnOpen)
        } header: {
            Text("Open with")
        } footer: {
            Text("You can also set a keyboard shortcut for \u{201C}Open or Close the Island\u{201D}.")
        }

        Section("Show") {
            Toggle("Now Playing", isOn: $settings.value.showsNowPlaying)
            Toggle("Volume and brightness", isOn: $settings.value.replacesSystemHUD)
            Toggle("File shelf", isOn: $settings.value.showsShelf)
            Toggle("Calendar", isOn: $settings.value.showsCalendar)
            Toggle("Timers", isOn: $settings.value.showsTimers)
            Toggle("Battery and AirPods", isOn: $settings.value.showsBattery)
        }

        Section {
            Toggle("Dynamic Glass", isOn: $settings.value.dynamicGlass)
            Toggle("Hide from screenshots and recordings", isOn: $settings.value.hiddenFromCapture)
        } header: {
            Text("Look")
        } footer: {
            Text("Dynamic Glass is black at the camera, fading into glass; in Low Power Mode the island is solid black. Turn off hiding to show the island in screenshots, screen recordings and screen sharing.")
        }
    }
}
