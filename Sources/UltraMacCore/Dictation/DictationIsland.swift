import SwiftUI

/// What the island shows for dictation right now.
enum DictationIslandStage: Equatable {
    case none
    case recording(editing: Bool)
    case working
    case done
}

/// Decides what the island and the floating recorder each show. Pure, for tests.
enum DictationIslandRouting {
    /// The island shows dictation only when the user chose "In the notch" and the island is on.
    static func stage(
        phase: DictationPhase, isRevealed: Bool, isEditing: Bool,
        placement: IndicatorPlacement, islandRunning: Bool
    ) -> DictationIslandStage {
        guard placement == .notch, islandRunning else { return .none }
        switch phase {
        case .recording: return isRevealed ? .recording(editing: isEditing) : .none
        case .transcribing, .polishing: return .working
        case .done: return .done
        case .idle, .message, .recovery, .dictionary: return .none
        }
    }

    /// Whether the floating recorder stays hidden because the island shows the state instead.
    /// Notices, the recovery card and the "press Escape again" question still need the recorder.
    static func hudHidden(
        phase: DictationPhase, placement: IndicatorPlacement, islandRunning: Bool, cancelArmed: Bool
    ) -> Bool {
        guard placement == .notch, islandRunning, !cancelArmed else { return false }
        switch phase {
        case .recording, .transcribing, .polishing, .done: return true
        case .idle, .message, .recovery, .dictionary: return false
        }
    }

    /// Heights from 0 to 1 for the meter's bars: the newest `count` levels, quiet padded in front.
    static func meterLevels(_ levels: [Float], count: Int = 5) -> [Float] {
        let recent = levels.suffix(count).map { min(1, max(0, $0)) }
        return [Float](repeating: 0, count: count - recent.count) + recent
    }
}

extension IndicatorPlacement {
    /// Where the floating recorder goes. "In the notch" falls back to the default
    /// whenever the recorder is shown anyway: island off, or a question to answer.
    var recorderPlacement: IndicatorPlacement { self == .notch ? .followDisplay : self }
}

/// Shows dictation next to the notch: a red microphone, then a level meter while
/// recording, a spinner while transcribing, and a check when the text is in.
@MainActor
final class DictationIsland {
    static let activityID = "dictation"
    /// How long the "Inserted" check stays.
    static let doneSeconds: TimeInterval = 1

    private let controller: DictationController
    private let center: IslandCenter
    private var loop: ObservationLoop<DictationIslandStage>?
    private var shown: DictationIslandStage = .none

    init(controller: DictationController, center: IslandCenter = .shared) {
        self.controller = controller
        self.center = center
        loop = ObservationLoop(
            read: { [controller, center] in
                DictationIslandRouting.stage(
                    phase: controller.phase, isRevealed: controller.isRevealed, isEditing: controller.isEditing,
                    placement: controller.settings.value.indicator, islandRunning: center.isRunning
                )
            },
            apply: { [weak self] in self?.show($0) }
        )
    }

    func stop() {
        loop?.stop()
        loop = nil
        center.end(Self.activityID)
        shown = .none
    }

    private func show(_ stage: DictationIslandStage) {
        guard stage != shown else { return }
        let previous = shown
        shown = stage
        let id = Self.activityID
        switch stage {
        case .none:
            // The check goes away by itself, even though the phase is already idle.
            if previous != .done { center.end(id) }
        case .recording(let editing):
            center.post(IslandActivity(
                id: id, kind: .live,
                leading: DictationIslandMic(editing: editing),
                trailing: DictationIslandMeter(controller: controller)
            ))
        case .working:
            center.post(IslandActivity(
                id: id, kind: .live,
                leading: Image(systemName: "mic.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.7)),
                trailing: ProgressView().controlSize(.small).tint(.white)
            ))
        case .done:
            center.post(IslandActivity(
                id: id, kind: .live,
                leading: Image(systemName: "checkmark.circle.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(.green),
                trailing: Text("Inserted").font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.85)),
                expiresAt: Date().addingTimeInterval(Self.doneSeconds)
            ))
        }
    }
}

/// The red microphone, pulsing while it listens. Purple while editing by voice.
private struct DictationIslandMic: View {
    let editing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: "mic.fill")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(editing ? Color.purple : Color.red)
            .symbolEffect(.pulse, isActive: !reduceMotion)
            .accessibilityLabel(editing ? "Editing by voice" : "Recording")
    }
}

/// A few bars that follow the voice. Reads the controller's levels itself, so the
/// activity is posted once and the bars still move.
private struct DictationIslandMeter: View {
    let controller: DictationController

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(DictationIslandRouting.meterLevels(controller.levels).enumerated()), id: \.offset) { _, level in
                Capsule()
                    .fill(.white.opacity(0.55 + Double(level) * 0.45))
                    .frame(width: 2.5, height: 4 + CGFloat(level) * 14)
            }
        }
        .frame(height: 18)
        .accessibilityHidden(true)
    }
}
