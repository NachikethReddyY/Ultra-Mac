import AppKit

/// Start feedback while the finger is still moving into the notch. AppKit
/// chooses the active device and suppresses feedback without finger contact.
@MainActor
final class IslandHaptics {
    private let perform: (NSHapticFeedbackManager.FeedbackPattern) -> Void
    private var enteredAt: ContinuousClock.Instant?
    private var followUp: Task<Void, Never>?
    private static let spacing: Duration = .milliseconds(85)

    init(perform: @escaping (NSHapticFeedbackManager.FeedbackPattern) -> Void = {
        NSHapticFeedbackManager.defaultPerformer.perform($0, performanceTime: .now)
    }) {
        self.perform = perform
    }

    func entered() {
        guard enteredAt == nil else { return }
        enteredAt = .now
        perform(.alignment)
    }

    func opened() {
        // Clicks, swipes and shortcuts can open without a preceding hover.
        entered()
        let delay = Self.spacing - (ContinuousClock.now - (enteredAt ?? .now))
        enteredAt = nil
        if delay <= .zero {
            perform(.generic)
        } else {
            followUp = Task { [weak self] in
                do { try await Task.sleep(for: delay) } catch { return }
                self?.perform(.generic)
            }
        }
    }

    func leftBeforeOpening() { enteredAt = nil }

    func cancel() {
        enteredAt = nil
        followUp?.cancel()
        followUp = nil
    }
}
