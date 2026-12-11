import CoreAudio
import Foundation

/// Calls back, debounced, when the default output device's volume or mute
/// changes, and when the default output device itself changes.
@MainActor
final class HUDVolumeObserver {
    private struct Listener {
        let object: AudioObjectID
        var address: AudioObjectPropertyAddress
        let block: AudioObjectPropertyListenerBlock
    }

    private var listeners: [Listener] = []
    private var debounce: DispatchWorkItem?
    private var onVolumeChange: (() -> Void)?
    private var onDeviceChange: (() -> Void)?
    private var isRunning = false
    /// A device change in the debounce window wins over a plain volume change.
    private var pendingDeviceChange = false

    private static let delay: TimeInterval = 0.08

    init() {}

    func start(onVolumeChange: @escaping () -> Void, onDeviceChange: @escaping () -> Void) {
        guard !isRunning else { return }
        isRunning = true
        self.onVolumeChange = onVolumeChange
        self.onDeviceChange = onDeviceChange

        var devices = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        add(AudioObjectID(kAudioObjectSystemObject), &devices) { [weak self] in
            self?.listenToDevice()
            self?.schedule(device: true)
        }
        listenToDevice()
    }

    func stop() {
        isRunning = false
        debounce?.cancel()
        debounce = nil
        pendingDeviceChange = false
        for listener in listeners {
            var address = listener.address
            AudioObjectRemovePropertyListenerBlock(listener.object, &address, .main, listener.block)
        }
        listeners = []
        onVolumeChange = nil
        onDeviceChange = nil
    }

    /// Watches the volume and mute of whichever device is the default now.
    private func listenToDevice() {
        // Drop the previous device's listeners; keep the system-object one (first).
        let system = AudioObjectID(kAudioObjectSystemObject)
        for listener in listeners where listener.object != system {
            var address = listener.address
            AudioObjectRemovePropertyListenerBlock(listener.object, &address, .main, listener.block)
        }
        listeners.removeAll { $0.object != system }

        guard let device = CoreAudioVolume.defaultOutputDevice() else { return }
        let scope = kAudioDevicePropertyScopeOutput
        let selectors: [(AudioObjectPropertySelector, AudioObjectPropertyElement)] = [
            (0x766D_7663, kAudioObjectPropertyElementMain),
            (kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyElementMain),
            (kAudioDevicePropertyVolumeScalar, 1), (kAudioDevicePropertyVolumeScalar, 2),
            (kAudioDevicePropertyMute, kAudioObjectPropertyElementMain),
            (kAudioDevicePropertyMute, 1), (kAudioDevicePropertyMute, 2),
        ]
        for (selector, element) in selectors {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
            add(device, &address) { [weak self] in self?.schedule(device: false) }
        }
    }

    private func add(_ object: AudioObjectID, _ address: inout AudioObjectPropertyAddress, _ action: @escaping @MainActor () -> Void) {
        // The block runs on the main queue, so it is on the main actor.
        let block: AudioObjectPropertyListenerBlock = { _, _ in
            MainActor.assumeIsolated { action() }
        }
        guard AudioObjectAddPropertyListenerBlock(object, &address, .main, block) == noErr else { return }
        listeners.append(Listener(object: object, address: address, block: block))
    }

    private func schedule(device: Bool) {
        debounce?.cancel()
        pendingDeviceChange = pendingDeviceChange || device
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isRunning else { return }
                let deviceChanged = self.pendingDeviceChange
                self.pendingDeviceChange = false
                if deviceChanged { self.onDeviceChange?() } else { self.onVolumeChange?() }
            }
        }
        debounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.delay, execute: work)
    }
}
