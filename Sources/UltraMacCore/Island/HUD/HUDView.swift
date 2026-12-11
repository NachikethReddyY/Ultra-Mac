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

/// The percentage right of the notch.
struct HUDPercent: View {
    let reading: HUDReading

    var body: some View {
        Text(reading.muted && reading.target == .volume ? "Muted" : "\(Int((reading.level * 100).rounded()))%")
            .font(.system(size: 12, weight: .bold, design: .rounded).monospacedDigit())
            .foregroundStyle(.white.opacity(0.9))
            .contentTransition(.numericText())
            .animation(.snappy(duration: 0.14), value: reading.level)
    }
}

/// The level across the row under the notch: a thick rounded bar that fills
/// in the setting's colour, with a mark for each of the 16 key steps.
struct HUDLevel: View {
    let reading: HUDReading

    private var tint: Color {
        switch reading.target {
        case .volume: reading.muted ? .white.opacity(0.35) : .white
        case .brightness: IslandStyle.orange
        case .keyboardLight: IslandStyle.blue
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let level = CGFloat(min(max(reading.level, 0), 1))
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.18))
                Capsule()
                    .fill(tint)
                    .frame(width: max(8, proxy.size.width * level))
                    .opacity(level > 0 ? 1 : 0)
                // A hairline at each of the 16 key steps.
                ForEach(1..<16, id: \.self) { step in
                    Rectangle()
                        .fill(.black.opacity(0.25))
                        .frame(width: 1, height: 8)
                        .offset(x: proxy.size.width * CGFloat(step) / 16 - 0.5)
                }
            }
            .frame(height: 8)
            .frame(maxHeight: .infinity)
            .animation(.snappy(duration: 0.16), value: reading.level)
        }
        .accessibilityElement()
        .accessibilityLabel("Level")
        .accessibilityValue("\(Int((reading.level * 100).rounded())) percent")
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
