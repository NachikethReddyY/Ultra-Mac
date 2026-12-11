import Foundation
import Observation

/// Small helpers the modules share when they publish to the Dynamic Island.
/// Everything here is a no-op while the island is off.
enum IslandBridge {
    /// How long a notice (a screenshot was taken, space was freed) stays beside the notch.
    static let noticeSeconds: TimeInterval = 4

    /// "120 MB", the way Finder writes sizes.
    static func bytes(_ value: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: max(0, value))
    }

    /// "12/40", for a count that is still running.
    static func fraction(done: Int, total: Int) -> String {
        "\(max(0, done))/\(max(0, total))"
    }

    /// Progress from 0 to 1, safe for an empty job.
    static func progress(done: Int, total: Int) -> Double {
        guard total > 0 else { return 0 }
        return min(1, max(0, Double(done) / Double(total)))
    }
}

/// Runs `apply` now and again each time anything `read` looked at changes.
///
/// `read` is the only part that is watched, and it should only read state.
/// `apply` runs outside the watch, so posting to the island from it cannot
/// start another round by itself.
@MainActor
final class ObservationLoop<Value> {
    private let read: @MainActor () -> Value
    private let apply: @MainActor (Value) -> Void
    private var stopped = false

    init(read: @escaping @MainActor () -> Value, apply: @escaping @MainActor (Value) -> Void) {
        self.read = read
        self.apply = apply
        run()
    }

    func stop() { stopped = true }

    private func run() {
        guard !stopped else { return }
        let value = withObservationTracking {
            read()
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.run() }
            }
        }
        apply(value)
    }
}
