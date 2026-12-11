import AppKit
import SwiftUI

/// Picks the SF Symbol for a reading. Pure, for tests.
enum HUDSymbol {
    static func name(for reading: HUDReading) -> String {
        switch reading.target {
        case .volume:
            if reading.muted { return "speaker.slash.fill" }
            switch reading.level {
            case ..<0.001: return "speaker.fill"
            case ..<(1.0 / 3): return "speaker.wave.1.fill"
            case ..<(2.0 / 3): return "speaker.wave.2.fill"
            default: return "speaker.wave.3.fill"
            }
        case .brightness:
            return reading.level < 0.5 ? "sun.min.fill" : "sun.max.fill"
        case .keyboardLight:
            return reading.level < 0.5 ? "light.min" : "light.max"
        }
    }
}

/// The icon left of the notch.
struct HUDGlyph: View {
    let reading: HUDReading

    var body: some View {
        Image(systemName: HUDSymbol.name(for: reading))
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .contentTransition(.symbolEffect(.replace))
            .frame(width: 22)
    }
}

/// The level bar and percentage right of the notch.
struct HUDLevel: View {
    let reading: HUDReading

    private static let barWidth: CGFloat = 70

    var body: some View {
        HStack(spacing: 8) {
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.25))
                Capsule()
                    .fill(.white)
                    .frame(width: Self.barWidth * CGFloat(min(max(reading.level, 0), 1)))
            }
            .frame(width: Self.barWidth, height: 5)
            .animation(.snappy(duration: 0.14), value: reading.level)

            Text("\(Int((reading.level * 100).rounded()))")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 24, alignment: .trailing)
        }
    }
}

/// Plays the click macOS plays on a volume key, when the user has that turned
/// on in System Settings (Sound → "Play feedback when volume is changed").
@MainActor
final class HUDVolumeFeedback {
    private static let path = "/System/Library/LoginPlugins/BezelServices.loginPlugin/Contents/Resources/volume.aiff"
    private lazy var sound: NSSound? = NSSound(contentsOfFile: Self.path, byReference: true)

    /// Reads the global preference. Missing means off. Pure part, for tests.
    nonisolated static func isOn(_ value: Any?) -> Bool {
        switch value {
        case let number as NSNumber: number.boolValue
        case let string as String: ["1", "true", "yes"].contains(string.lowercased())
        default: false
        }
    }

    func play() {
        guard Self.isOn(UserDefaults.standard.object(forKey: "com.apple.sound.beep.feedback")) else { return }
        guard let sound, !sound.isPlaying else { return }
        sound.play()
    }
}
